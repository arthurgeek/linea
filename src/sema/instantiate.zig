const std = @import("std");
const testing = std.testing;

const Chain = @import("../support/chain.zig").Chain;
const types_mod = @import("types.zig");
const preconditions = @import("preconditions.zig");
const Typing = types_mod.Typing;
const TypeId = types_mod.TypeId;
const CallIndex = types_mod.CallIndex;
/// Sparse definition facts used by representation-specialized discovery.
pub const RepresentationFacts = @import("simd_facts.zig");
const DisposalPlan = @import("../ownership/cfg.zig").DisposalPlan;
const node = @import("../syntax/node.zig");
const Ast = @import("../syntax/ast.zig").Ast;
const ExpandedProgram = @import("../syntax/expanded_program.zig").ExpandedProgram;
const ModuleId = @import("../syntax/program.zig").ModuleId;
const Purpose = @import("resolve.zig").Purpose;
const DeclId = node.DeclId;
const ExprId = node.ExprId;
const TokenId = @import("../lexer/token.zig").TokenId;
const Resolution = @import("resolve.zig").Resolution;
const BindingId = @import("resolve.zig").BindingId;
const ClosureId = @import("resolve.zig").ClosureId;
const Sink = @import("../diagnostics/sink.zig").Sink;
const generated_calls = @import("../support/generated_calls.zig");
const typecheck = @import("typecheck.zig");
const equatableDecl = typecheck.equatableDecl;
const comparableDecl = typecheck.comparableDecl;
const sequenceDecl = typecheck.sequenceDecl;
const iteratorDecl = typecheck.iteratorDecl;
const traitMemberNamed = typecheck.traitMemberNamed;
const rendersDisplayItself = typecheck.rendersDisplayItself;
const FormattingDecls = typecheck.FormattingDecls;
const reportMissingImplementation = typecheck.reportMissingImplementation;
const reportBodilessOperation = typecheck.reportBodilessOperation;
const reportOversizedTypes = typecheck.reportOversizedTypes;
const symbol_names = @import("../support/symbol.zig");

/// Spells the symbol derived from an instance key.
///
/// Two modules may declare one name, and so may a type and the module it sits
/// in, so a symbol carries what it was reached through. Type arguments join
/// them for the same reason: two instantiations of one declaration are two
/// functions. The mutable pool is intentional: settling an implementation's
/// supplied trait arguments may intern types before the pool is sealed.
///
/// Injective by construction, whatever the names are spelled. A symbol is
/// either `route;` then `name[args]` or `Owner[args].name[args]`, or, for an
/// implementation's member, `Head;route;Trait[supplied].name[args]`; a
/// generated body's is `kind.N[args]`. It reads back in three steps:
///
/// - A route is dotted directory names, each an identifier or escaped as one
///   with `$`, so it holds only letters, digits, `_`, `.` and `$`. The longest
///   prefix in that alphabet is followed by `;` exactly when the symbol is a
///   declaration's and either has the first shape or a head that is a named
///   type with no arguments. Any other head opens a bracket or a parenthesis
///   first, and a generated body's `kind.N` is followed by `[` or by nothing.
/// - After that `;`, the longest prefix in the same alphabet is followed by
///   `;` only in the second shape. In the first it is `name`, `Owner` or
///   `Owner.name`, and is followed by `[` or by the end.
/// - Every bracketed list, and a head that is not a plain name, is a type
///   spelling, and a type spelling reads back by its own grammar: a quoted
///   default escapes its quote and backslash, an aggregate's text is length
///   prefixed, and arrays, callables and borrows close what they open. So a
///   list ends where its grammar ends, not at the first `]` or `;` a count of
///   characters meets -- a default's text may hold either.
///
/// A test's name is the string it is named by, quotes and escapes as written:
/// the closing quote ends it, so it is followed by nothing a name could hold.
///
/// Escaping is injective because `$` is always escaped, and the prefix is
/// constant; only a name shortened past the bound to a digest can collide,
/// which the module verifier reports.
fn symbolFor(
    gpa: std.mem.Allocator,
    ast: *const Ast,
    program: *const ExpandedProgram,
    d: DeclId,
    args: []const TypeId,
    pool: *Typing.Builder,
    self_ty: TypeId,
    impl_args: []const TypeId,
    representations: []const bool,
    component_requests: []const ComponentRequest,
    type_requests: []const TypeRequest,
    request_scope: ?TypeRequestSymbolScope,
) ![]const u8 {
    const written = ast.tokenText(ast.declName(d));
    if (ast.declIsExtern(d)) return gpa.dupe(u8, written);

    const owner = ast.memberOwner(d);
    const scope: []const u8 = if (owner == TokenId.none) "" else ast.tokenText(owner);
    var spelled: std.ArrayList(u8) = .empty;
    defer spelled.deinit(gpa);
    const shared = &pool.symbol_spelling;

    const enclosing = pool.view().implementationOf(d);
    const member_of = if (enclosing) |i|
        if (self_ty == .poison) i.ty else self_ty
    else
        TypeId.poison;
    const supplied = try gpa.alloc(TypeId, if (enclosing) |i| i.args.len else 0);
    defer gpa.free(supplied);
    if (enclosing) |i| for (i.args, supplied) |written_arg, *settled| {
        settled.* = try pool.substitute(written_arg, i.decl.index(), impl_args);
    };

    const typing = pool.view();
    if (ast.declIsProvided(d) and self_ty != .poison) {
        // A trait's provided operation is one body per type implementing the
        // trait, so it is named as that type's member is: the type first,
        // then the trait.
        const head = try typing.mangledNameWith(gpa, self_ty, shared);
        defer gpa.free(head);
        try spelled.appendSlice(gpa, head);
        try spelled.append(gpa, route_end);
        try appendRoute(&typing, gpa, &spelled, @intCast(program.moduleOf(d).index()));
        try spelled.appendSlice(gpa, scope);
        try typing.appendArgumentsWith(gpa, &spelled, impl_args, shared);
        try spelled.append(gpa, '.');
    } else if (enclosing != null and enclosing.?.ofATrait()) {
        const i = enclosing.?;
        const head = try typing.mangledNameWith(gpa, member_of, shared);
        defer gpa.free(head);
        try spelled.appendSlice(gpa, head);
        try spelled.append(gpa, route_end);

        const trait = DeclId.at(i.trait);
        try appendRoute(&typing, gpa, &spelled, @intCast(program.moduleOf(trait).index()));
        try spelled.appendSlice(gpa, ast.tokenText(ast.declName(trait)));
        try typing.appendArgumentsWith(gpa, &spelled, supplied, shared);
        try spelled.append(gpa, '.');
    } else {
        try appendRoute(&typing, gpa, &spelled, @intCast(program.moduleOf(d).index()));
        if (scope.len > 0) {
            try spelled.appendSlice(gpa, scope);
            try typing.appendArgumentsWith(gpa, &spelled, typing.appliedTo(member_of), shared);
            try spelled.append(gpa, '.');
        }
    }
    try spelled.appendSlice(gpa, written);
    try typing.appendArgumentsWith(gpa, &spelled, args, shared);
    try appendRepresentations(gpa, &spelled, representations);
    try appendComponentRequests(gpa, &spelled, component_requests);
    try appendTypeRequests(gpa, &spelled, type_requests, request_scope);

    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try symbol_names.appendBounded(gpa, &out, spelled.items);
    return out.toOwnedSlice(gpa);
}

/// What ends a declaration's module route, and a head that is a named type,
/// in a symbol: a character no route holds.
const route_end = ';';

/// The characters a module route is spelled with: dotted identifiers, and the
/// `$` that escapes a byte of a directory name no identifier holds.
const route_alphabet = "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_.$";

/// Appends a declaration's module route, dotted, and the `;` that ends it. The
/// root's route is empty and is ended all the same: omitting it left the root's
/// names bare, spelled exactly like another module's route.
fn appendRoute(typing: *const Typing, gpa: std.mem.Allocator, out: *std.ArrayList(u8), module: u32) !void {
    if (module < typing.module_paths.len) {
        const path = typing.module_paths[module];
        std.debug.assert(std.mem.indexOfNone(u8, path, route_alphabet) == null);
        try out.appendSlice(gpa, path);
    }
    try out.append(gpa, route_end);
}

/// The bodies the compiler generates rather than a declaration, each spelled
/// by its name and `@`. No declaration symbol starts that way: a declaration's
/// route or a named type's spelling is followed by `;`, `[` or `.`, and the one
/// type spelling with `@` after a name is a closure type's
/// (`types.closure_type_mark`), which no kind here is named.
const Kind = enum { lambda, closure_release, constructor, closure_entry, closure_settle, built_in };

/// What a generated body's symbol is named after: a type by its spelling, a
/// closure or constructor by its name (`Typing.closure_names`), a trait member
/// by its name.
/// Never by a type, closure, constructor or declaration ID: those follow the
/// order the program was checked in, and a program resumed from a checked
/// library numbers them after the library's.
const Identity = union(enum) {
    type: TypeId,
    closure: ClosureId,
    constructor: types_mod.ConstructorId,
    /// A trait member, named by its trait's module route, the trait and the
    /// member.
    member: struct { program: *const ExpandedProgram, trait: DeclId, member: DeclId },
};

fn symbolForGenerated(
    gpa: std.mem.Allocator,
    kind: Kind,
    identity: Identity,
    args: []const TypeId,
    self_ty: TypeId,
    impl_args: []const TypeId,
    pool: *Typing.Builder,
    representations: []const bool,
    component_requests: []const ComponentRequest,
    type_requests: []const TypeRequest,
    request_scope: ?TypeRequestSymbolScope,
) ![]const u8 {
    var spelled: std.ArrayList(u8) = .empty;
    defer spelled.deinit(gpa);
    try spellGenerated(gpa, &spelled, kind, identity, args, self_ty, impl_args, pool);
    try appendRepresentations(gpa, &spelled, representations);
    try appendComponentRequests(gpa, &spelled, component_requests);
    try appendTypeRequests(gpa, &spelled, type_requests, request_scope);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(gpa);
    try symbol_names.appendBounded(gpa, &out, spelled.items);
    return out.toOwnedSlice(gpa);
}

/// A terminal suffix, outside the type spelling grammar. All body families
/// include the ordered signature before bounded hashing, so generated bodies
/// cannot share a symbol when their representation keys differ.
fn appendRepresentations(gpa: std.mem.Allocator, out: *std.ArrayList(u8), modes: []const bool) !void {
    if (modes.len == 0) return;
    try out.appendSlice(gpa, "!simd[");
    for (modes) |mode| try out.append(gpa, if (mode) '1' else '0');
    try out.append(gpa, ']');
}

/// Appends a generated body's spelling, before a symbol escapes it.
fn spellGenerated(
    gpa: std.mem.Allocator,
    spelled: *std.ArrayList(u8),
    kind: Kind,
    identity: Identity,
    args: []const TypeId,
    self_ty: TypeId,
    impl_args: []const TypeId,
    pool: *Typing.Builder,
) !void {
    try spelled.appendSlice(gpa, @tagName(kind));
    try spelled.append(gpa, '@');
    const view = pool.view();
    const shared = &pool.symbol_spelling;
    switch (identity) {
        .type => |ty| try view.appendArgumentsWith(gpa, spelled, &.{ty}, shared),
        .closure => |closure| try Typing.appendBodyName(gpa, spelled, view.closure_names, closure.index()),
        .constructor => |constructor| try Typing.appendBodyName(gpa, spelled, view.constructor_names, @intFromEnum(constructor)),
        .member => |at| {
            const ast = &at.program.ast;
            try appendRoute(&view, gpa, spelled, @intCast(at.program.moduleOf(at.trait).index()));
            try spelled.appendSlice(gpa, ast.tokenText(ast.declName(at.trait)));
            try spelled.append(gpa, '.');
            try spelled.appendSlice(gpa, ast.tokenText(ast.declName(at.member)));
        },
    }
    try view.appendArgumentsWith(gpa, spelled, args, shared);
    if (self_ty != .poison) try view.appendArgumentsWith(gpa, spelled, &.{self_ty}, shared);
    if (impl_args.len > 0) {
        try spelled.appendSlice(gpa, ".impl");
        try view.appendArgumentsWith(gpa, spelled, impl_args, shared);
    }
}

/// The slots a routed bracket's path is read with: one per parameter of the
/// projection, each filled by what the site wrote there. Discovery and
/// lowering both read a path through these, so which slot a name in the path
/// reaches, which slots the site's own expression may see, and under which
/// instance it is read are answered once. `Under` is how the reader names
/// the instance a body is read under, and `Value` what it keeps of a slot it
/// has read: nothing for discovery, the lowered value for lowering.
///
/// **Bound:** two slots per bracket nested at the point being read; nothing
/// per program.
pub fn ProjectionSlots(comptime Under: type, comptime Value: type) type {
    return struct {
        const Self = @This();

        items: std.ArrayList(Slot) = .empty,
        visible: usize = 0,

        pub const Slot = struct {
            /// The parameter the path names.
            binding: BindingId,
            /// What the site wrote in its place, or `.none` where what fills
            /// the slot is a value rather than an expression: a lending walk
            /// fills both slots with values it has, the head it evaluated once
            /// and the position the traversal handed over.
            wrote: ExprId,
            /// The instance of the function that wrote the expression. The
            /// path is read under the projection member's instance, and a
            /// generic call in what the site wrote is built for the site's.
            instance: Under,
            /// What the reader kept of the slot once it read it.
            value: Value,
            /// Whether reading the path asked for what the site wrote.
            read: bool = false,
            /// How many slots were open at the site, before this bracket
            /// opened its own. What the site wrote reaches only those: a
            /// projection that forwards to itself through a generic layer
            /// (`self.next[i]` inside `Mw[H]`, instantiated at `Mw[Mw[R]]`)
            /// opens slots for the same parameters again, and the outer
            /// site's `self` names the outer slot, never the inner one.
            site: usize,
            /// How many expressions written outside this slot's bracket are
            /// being read; the slot is out of their reach while any is.
            hidden: u32 = 0,
        };

        pub fn deinit(self: *Self, gpa: std.mem.Allocator) void {
            self.items.deinit(gpa);
        }

        /// Where the next bracket's slots begin, and what `close` returns to.
        pub fn mark(self: *const Self) usize {
            return self.items.items.len;
        }

        pub fn close(self: *Self, at: usize) void {
            for (self.items.items[at..]) |slot| std.debug.assert(slot.hidden == 0);
            self.visible -= self.items.items.len - at;
            self.items.shrinkRetainingCapacity(at);
        }

        /// Whether the current expression belongs to a spliced implementation
        /// path, rather than the source site. Entering a slot's original
        /// operand hides every intervening path, even through nesting.
        pub fn insidePath(self: *const Self) bool {
            return self.visible != 0;
        }

        /// Opens a slot for `binding`, filled at a site whose own slots begin
        /// at `site`, and answers its index.
        pub fn open(self: *Self, gpa: std.mem.Allocator, site: usize, binding: BindingId, wrote: ExprId, instance: Under, value: Value) std.mem.Allocator.Error!usize {
            const at = self.items.items.len;
            try self.items.append(gpa, .{ .binding = binding, .wrote = wrote, .instance = instance, .value = value, .site = site });
            self.visible += 1;
            return at;
        }

        /// Which slot a name reaches, or null where it reaches none: the
        /// innermost one open for the binding it names and in reach.
        pub fn reached(self: *const Self, ast: *const Ast, resolution: *const Resolution, id: ExprId) ?usize {
            if (self.items.items.len == 0) return null;
            const at = ast.withoutGroups(id);
            if (ast.exprTag(at) != .name_ref) return null;
            const target = resolution.targetOf(at);
            if (target == BindingId.none) return null;
            var i = self.items.items.len;
            while (i > 0) {
                i -= 1;
                const slot = self.items.items[i];
                if (slot.hidden == 0 and slot.binding == target) return i;
            }
            return null;
        }

        /// What `enter` changed, for `leave` to put back.
        pub const Entered = struct { from: usize, until: usize, instance: Under };

        /// Prepares to read what the site wrote in slot `at`: under the
        /// site's instance, with the slots opened since its bracket hidden,
        /// since the expression was written where only the slots open before
        /// it were in reach. Slots its own brackets open stay visible.
        /// Indices, not a slice: reading may open slots and move the list.
        pub fn enter(self: *Self, at: usize, instance: *Under) Entered {
            const slot = &self.items.items[at];
            slot.read = true;
            const entered: Entered = .{ .from = slot.site, .until = self.items.items.len, .instance = instance.* };
            instance.* = slot.instance;
            for (self.items.items[entered.from..entered.until]) |*hidden| {
                if (hidden.hidden == 0) self.visible -= 1;
                hidden.hidden += 1;
            }
            return entered;
        }

        pub fn leave(self: *Self, entered: Entered, instance: *Under) void {
            for (self.items.items[entered.from..entered.until]) |*hidden| {
                hidden.hidden -= 1;
                if (hidden.hidden == 0) self.visible += 1;
            }
            instance.* = entered.instance;
        }
    };
}

test "projection slot visibility follows nested source operands" {
    const gpa = std.testing.allocator;
    var slots: ProjectionSlots(u8, u8) = .{};
    defer slots.deinit(gpa);
    var instance: u8 = 1;
    const outer = slots.mark();
    const first = try slots.open(gpa, outer, .at(1), .at(1), 1, 0);
    try std.testing.expect(slots.insidePath());
    const inner = slots.mark();
    const second = try slots.open(gpa, inner, .at(2), .at(2), 2, 0);
    const entered_second = slots.enter(second, &instance);
    try std.testing.expect(slots.insidePath());
    const entered_first = slots.enter(first, &instance);
    try std.testing.expect(!slots.insidePath());
    const nested = slots.mark();
    _ = try slots.open(gpa, nested, .at(3), .at(3), 1, 0);
    try std.testing.expect(slots.insidePath());
    slots.close(nested);
    try std.testing.expect(!slots.insidePath());
    slots.leave(entered_first, &instance);
    try std.testing.expect(slots.insidePath());
    slots.leave(entered_second, &instance);
    slots.close(inner);
    try std.testing.expect(slots.insidePath());
    slots.close(outer);
    try std.testing.expect(!slots.insidePath());
}

/// Where a delegated projection's path leads at one concrete receiver: the
/// field it forwards through, and then either the implementation that field's
/// type answers the bracket with or, where none does, the element its key
/// selects. Discovery follows the route to reach the bodies it needs and
/// lowering to the address it emits, so the two choose it alike.
pub const DelegatedRoute = struct {
    /// The type the bracket is forwarded to: the field's, or the receiver's
    /// where the projection forwards it whole.
    field_ty: TypeId,
    /// The implementation the forwarded bracket reads through, its arguments
    /// settled at this receiver; null where the forwarded value is an array
    /// the bracket indexes directly.
    backing: ?types_mod.Expansion,
    /// The key an array is indexed by, or null where it is the type of the
    /// position the site wrote.
    key: ?TypeId,
    /// The arguments `backing` holds where the route settled them.
    owned_args: []TypeId = &.{},

    pub fn deinit(self: DelegatedRoute, gpa: std.mem.Allocator) void {
        if (self.owned_args.len > 0) gpa.free(self.owned_args);
    }
};

/// The route a delegated projection takes at `receiver_ty`, read under
/// `instance`, which settles the types the projection was written with.
pub fn delegatedRoute(
    gpa: std.mem.Allocator,
    pool: *Typing.Builder,
    typing: *const Typing,
    instance: anytype,
    found: types_mod.Expansion,
    delegation: types_mod.DelegatedProjection,
    receiver_ty: TypeId,
) std.mem.Allocator.Error!DelegatedRoute {
    const field_ty = if (delegation.field) |field| pool.view().fieldType(receiver_ty, field) else receiver_ty;
    if (delegation.deferred_trait == null and delegation.backing == null) return .{ .field_ty = field_ty, .backing = null, .key = null };
    const bound = try gpa.alloc(TypeId, found.impl_args.len);
    defer gpa.free(bound);
    for (found.impl_args, bound) |written, *settled| settled.* = try instance.through(pool, written);
    if (delegation.deferred_trait) |trait| {
        const key = if (delegation.field == null) try instance.through(pool, delegation.key_type) else try pool.substitute(delegation.key_type, found.member.index(), bound);
        return .{ .field_ty = field_ty, .backing = try pool.projectionFor(typing, trait, key, field_ty), .key = key };
    }
    const row = delegation.backing.?;
    const args = try gpa.alloc(TypeId, delegation.backing_args.len);
    errdefer gpa.free(args);
    for (delegation.backing_args, args) |written, *settled|
        settled.* = try pool.substitute(written, found.member.index(), bound);
    var backing = typing.expansions[row];
    backing.impl_args = args;
    return .{ .field_ty = field_ty, .backing = backing, .key = null, .owned_args = args };
}

/// The identity of one instance, and the whole of it.
///
/// The key is the tuple and nothing else: which declaration, at which nominal
/// member and implementation type arguments, running for which `Self`. Every
/// checker-side property that does not participate in type identity -- where a
/// record was settled, which bound admitted a type, which region lent a value
/// -- is excluded by construction, because equality below reads these
/// fields and can read nothing else. Two calls with the same key name one
/// instance; different keys never share a symbol, which is derived from the
/// key downstream rather than carried as identity of its own.
pub const BodyOrigin = types_mod.BodyOrigin;

/// A concrete implementation's declaration already identifies its receiver;
/// a generic implementation needs the concrete receiver in its instance key.
pub fn receiverKeying(ast: *const Ast, implementation: DeclId, held: TypeId) TypeId {
    return if (ast.declTypeParams(implementation).len == 0) .poison else held;
}

pub const InherentHead = struct { held: TypeId, impl_args: []const TypeId };

/// Reads an inherent implementation's arguments from the pool discovery is
/// still building, settling them where they are not yet recorded.
const PoolArguments = struct {
    pool: *Typing.Builder,

    fn of(self: PoolArguments, implementation: types_mod.ImplementationId, receiver: TypeId) std.mem.Allocator.Error!?[]const TypeId {
        return self.pool.implementationArguments(implementation, &.{}, receiver);
    }
};

/// Reads the arguments discovery recorded, which lowering consumes without
/// settling anything.
pub const RecordedArguments = struct {
    typing: *const Typing,

    pub fn of(self: RecordedArguments, implementation: types_mod.ImplementationId, receiver: TypeId) error{}!?[]const TypeId {
        return self.typing.implementationArgumentsWithin(.none, implementation, &.{}, receiver);
    }
};

/// The receiver keying and implementation arguments of a member of an
/// inherent implementation, for a concrete receiver, or null where the member
/// belongs to no implementation or its implementation does not apply to the
/// receiver. Discovery and lowering both key an instance through this one
/// routine, each reading the arguments through its own `arguments.of`, so a
/// call and a function value naming the member cannot disagree about what the
/// absence of an implementation means.
pub fn inherentHead(ast: *const Ast, typing: *const Typing, member: DeclId, receiver: TypeId, arguments: anytype) !?InherentHead {
    const enclosing = typing.implementationOf(member) orelse return null;
    return .{
        .held = receiverKeying(ast, enclosing.decl, receiver),
        .impl_args = try arguments.of(typing.implementationIdOf(member).?, receiver) orelse return null,
    };
}

pub const SelectedMember = struct {
    body: BodyOrigin,
    self_ty: TypeId,
    impl_args: []const TypeId,
};

pub fn selectedMember(ast: *const Ast, typing: *const Typing, choice: types_mod.ImplementationChoice, member: DeclId) ?SelectedMember {
    // A trait's provided operation is its own body at every type that
    // implements the trait, keyed by that type as its `Self` and by the
    // trait's arguments it was reached through, which stand for the trait's
    // parameters as an implementation's arguments stand for its own.
    if (ast.declIsProvided(member)) return switch (choice.supplier) {
        .bound => null,
        .declared, .closure_release => .{ .body = .{ .declaration = member }, .self_ty = choice.receiver, .impl_args = choice.trait_args },
    };
    return switch (choice.supplier) {
        .bound => null,
        .closure_release => if (typing.closure_release != null and typing.closure_release.?.member == member)
            .{ .body = .{ .closure_release = choice.receiver }, .self_ty = .poison, .impl_args = &.{} }
        else
            null,
        .declared => |id| blk: {
            const row = typing.implementations[id.index()];
            if (row.isAmbient()) break :blk null;
            const supplied = typing.supply_index.memberOf(row.decl, member) orelse break :blk null;
            break :blk .{ .body = .{ .declaration = supplied }, .self_ty = receiverKeying(ast, row.decl, choice.receiver), .impl_args = choice.impl_args };
        },
    };
}

/// The body a function value naming `trait`'s `member` holds, for one
/// implementation choice: the member that implementation supplies; for an
/// operation the compiler provides, a body generated to perform it. Null
/// where the receiver
/// answers only through an observation of itself, which no body taking the
/// receiver as it is can stand for.
pub fn valueMember(ast: *const Ast, typing: *const Typing, choice: types_mod.ImplementationChoice, trait: DeclId, member: DeclId) ?SelectedMember {
    if (choice.observations != 0) return null;
    const at: types_mod.OperationAt = .{ .trait = trait, .member = member, .receiver = choice.receiver };
    if (selectedMember(ast, typing, choice, member)) |selected| return selected;
    return switch (choice.supplier) {
        .declared => |id| if (typing.implementations[id.index()].isAmbient())
            .{ .body = .{ .built_in = at }, .self_ty = .poison, .impl_args = &.{} }
        else
            null,
        .bound, .closure_release => null,
    };
}

/// The signature a generated operation's body has: its trait member's,
/// with `Self`, which the member's signature places after its own parameters,
/// read as the receiver. The operations the compiler provides take no
/// parameters of their own.
pub fn builtInSignature(ast: *const Ast, typing: *const Typing, pool: *Typing.Builder, built_in: types_mod.OperationAt) std.mem.Allocator.Error!TypeId {
    std.debug.assert(ast.declTypeParams(built_in.member).len == 0);
    return pool.substitute(typing.declSignature(built_in.member), @intCast(built_in.member.index()), &.{built_in.receiver});
}

pub const ClosureReleaseCall = struct {
    field: types_mod.FieldOrdinal,
    callee: InstanceId,
};

pub const ClosureReleasePlan = struct {
    signature: TypeId,
    calls: []const ClosureReleaseCall,
};

/// The key of the instance a closure of this type runs as: the closure and
/// what its type is instantiated over. Its enclosing body's instance key
/// differs for a provided operation, whose substitution also binds `Self`, so
/// every path reaching a closure body -- a direct call, a function value, a
/// generic callable, an erased entry -- keys it here, from its type. The
/// argument slices borrow the pool's storage.
fn closureKey(pool: *const Typing.Builder, closure: types_mod.ClosureType) InstanceKey {
    return .{ .body = .{ .closure = closure.closure }, .args = pool.closureArgs(closure), .self_ty = closure.self_ty, .impl_args = pool.closureImplArgs(closure) };
}

/// Closure lexical request slots use the exact existing substitution order:
/// own arguments, selected Self, then enclosing implementation arguments.
/// The slot describes a source variable, never the current truth of a mode.
const ClosedClosureArguments = struct {
    const Argument = struct { parameter: RepresentationFacts.TypeParameterKey, ty: TypeId };

    fn hasSelf(pool: anytype, closure: types_mod.ClosureType) bool {
        const descriptor = pool.closureOf(closure.closure);
        return closure.self_ty != .poison and descriptor.parameters.owner != .none;
    }

    fn scopeCount(pool: anytype, closure: types_mod.ClosureType) usize {
        return @as(usize, closure.arg_count) + @intFromBool(hasSelf(pool, closure)) + closure.impl_arg_count;
    }

    fn count(pool: *const Typing, closure: types_mod.ClosureType) usize {
        return 2 * scopeCount(pool, closure);
    }

    fn at(pool: anytype, closure: types_mod.ClosureType, ordinal: usize) ?Argument {
        const width = scopeCount(pool, closure);
        if (ordinal >= 2 * width) return null;
        var answer = scopeAt(pool, closure, ordinal % width) orelse return null;
        if (ordinal >= width) answer.parameter.kind = .construction;
        return answer;
    }

    fn scopeAt(pool: anytype, closure: types_mod.ClosureType, ordinal: usize) ?Argument {
        const descriptor = pool.closureOf(closure.closure);
        if (ordinal < closure.arg_count) return .{ .parameter = .{ .owner = descriptor.enclosing, .ordinal = @intCast(ordinal) }, .ty = pool.closureArgs(closure)[ordinal] };
        var offset = ordinal - closure.arg_count;
        if (hasSelf(pool, closure)) {
            if (offset == 0) return .{
                .parameter = .{ .owner = if (descriptor.parameters.provided) descriptor.enclosing else descriptor.parameters.owner, .ordinal = if (descriptor.parameters.provided) closure.arg_count else closure.impl_arg_count },
                .ty = closure.self_ty,
            };
            offset -= 1;
        }
        if (offset >= closure.impl_arg_count) return null;
        return .{ .parameter = .{ .owner = descriptor.parameters.owner, .ordinal = @intCast(offset) }, .ty = pool.closureImplArgs(closure)[offset] };
    }

    fn indexOf(pool: *const Typing, closure: types_mod.ClosureType, parameter: RepresentationFacts.TypeParameterKey) ?u32 {
        const base = scopeIndexOf(pool, closure, parameter) orelse return null;
        return std.math.cast(u32, @as(usize, base) + if (parameter.kind == .construction) scopeCount(pool, closure) else 0);
    }

    fn scopeIndexOf(pool: *const Typing, closure: types_mod.ClosureType, parameter: RepresentationFacts.TypeParameterKey) ?u32 {
        const descriptor = pool.closureOf(closure.closure);
        if (parameter.owner == descriptor.enclosing and parameter.ordinal < closure.arg_count) return parameter.ordinal;
        if (hasSelf(pool, closure)) {
            const self_owner = if (descriptor.parameters.provided) descriptor.enclosing else descriptor.parameters.owner;
            const self_ordinal = if (descriptor.parameters.provided) closure.arg_count else closure.impl_arg_count;
            if (parameter.owner == self_owner and parameter.ordinal == self_ordinal) return closure.arg_count;
        }
        if (parameter.owner != descriptor.parameters.owner or parameter.ordinal >= closure.impl_arg_count) return null;
        return std.math.cast(u32, @as(usize, closure.arg_count) + @intFromBool(hasSelf(pool, closure)) + parameter.ordinal);
    }
};

fn requestTypeArgument(pool: anytype, ty: TypeId, ordinal: u32) ?TypeId {
    const descriptor = pool.get(ty);
    if (descriptor == .closure) return if (ClosedClosureArguments.at(pool, descriptor.closure, ordinal)) |argument| argument.ty else null;
    const instance = pool.instanceOf(ty) orelse return null;
    const arguments = pool.argsOf(instance);
    return if (ordinal < arguments.len) arguments[ordinal] else null;
}

fn appendRequestPath(gpa: std.mem.Allocator, out: *std.ArrayList(u8), path: []const ComponentProjection) !void {
    for (path) |step| switch (step) {
        .field => |ordinal| try out.print(gpa, ".f{d}", .{ordinal.index()}),
        .element => try out.appendSlice(gpa, ".e"),
        .creator_result => try out.appendSlice(gpa, ".expected_result"),
        .type_argument => |ordinal| try out.print(gpa, ".t{d}", .{ordinal}),
        .payload => |part| try out.print(gpa, ".v{d}p{d}", .{ @intFromEnum(part.variant), part.index }),
    };
}

/// A sparse, statically demanded component path. Element denotes a summary,
/// never an individual runtime lane. These keys do not participate in TypeIds.
fn appendComponentRequests(gpa: std.mem.Allocator, out: *std.ArrayList(u8), requests: []const ComponentRequest) !void {
    if (requests.len == 0) return;
    try out.appendSlice(gpa, "!components[");
    for (requests) |request| {
        try out.print(gpa, "{d}", .{request.parameter});
        try appendRequestPath(gpa, out, request.path);
        try out.append(gpa, ';');
    }
    try out.append(gpa, ']');
}

pub const ComponentProjection = union(enum) {
    field: types_mod.FieldOrdinal,
    element,
    /// Compile-time application port. It names no stored/runtime field.
    type_argument: u32,
    /// Compile-time creation expectation, never a stored callable field.
    creator_result,
    payload: struct { variant: types_mod.VariantOrdinal, index: u32 },
};
const ComponentRequest = struct { parameter: u32, path: []const ComponentProjection };
/// Creation-context result requests are neither runtime parameters nor generic
/// type parameters. Only demanded positive result paths enter codegen identity.
const CreatorResultRequest = struct { path: []const ComponentProjection };
const SchemaRequest = struct { input: RepresentationFacts.SchemaInputId, path: []const ComponentProjection };

fn schemaRequestLess(_: void, a: SchemaRequest, b: SchemaRequest) bool {
    if (a.input != b.input) return @intFromEnum(a.input) < @intFromEnum(b.input);
    return componentRequestLess({}, .{ .parameter = 0, .path = a.path }, .{ .parameter = 0, .path = b.path });
}

fn schemaRequestsEqual(a: []const SchemaRequest, b: []const SchemaRequest) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if (left.input != right.input or left.path.len != right.path.len) return false;
        for (left.path, right.path) |x, y| if (!std.meta.eql(x, y)) return false;
    }
    return true;
}

fn appendSchemaRequests(gpa: std.mem.Allocator, out: *std.ArrayList(u8), requests: []const SchemaRequest) !void {
    if (requests.len == 0) return;
    try out.appendSlice(gpa, "!schemas[");
    for (requests) |request| {
        try out.print(gpa, "{d}", .{@intFromEnum(request.input)});
        try appendRequestPath(gpa, out, request.path);
        try out.append(gpa, ';');
    }
    try out.append(gpa, ']');
}

fn creatorResultLess(_: void, a: CreatorResultRequest, b: CreatorResultRequest) bool {
    return componentRequestLess({}, .{ .parameter = 0, .path = a.path }, .{ .parameter = 0, .path = b.path });
}

fn creatorResultsEqual(a: []const CreatorResultRequest, b: []const CreatorResultRequest) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if (x.path.len != y.path.len) return false;
        for (x.path, y.path) |left, right| if (!std.meta.eql(left, right)) return false;
    }
    return true;
}

fn appendCreatorResults(gpa: std.mem.Allocator, out: *std.ArrayList(u8), requests: []const CreatorResultRequest) !void {
    if (requests.len == 0) return;
    try out.appendSlice(gpa, "!expected_result[");
    for (requests) |request| {
        try appendRequestPath(gpa, out, request.path);
        try out.append(gpa, ';');
    }
    try out.append(gpa, ']');
}
/// Positive compile-time type requests, separate from value/capture modes.
/// Paths denote demanded components, never runtime lanes or ABI arguments.
pub const TypeRequest = struct { parameter: RepresentationFacts.TypeParameterKey, path: []const ComponentProjection };

fn freeRequestPaths(gpa: std.mem.Allocator, requests: anytype) void {
    for (requests) |request| gpa.free(request.path);
    gpa.free(requests);
}

fn copyRequestPaths(comptime T: type, gpa: std.mem.Allocator, requests: []const T) ![]T {
    const copied = try gpa.alloc(T, requests.len);
    errdefer gpa.free(copied);
    var built: usize = 0;
    errdefer for (copied[0..built]) |request| gpa.free(request.path);
    for (requests, copied) |source, *destination| {
        destination.* = source;
        destination.path = try gpa.dupe(ComponentProjection, source.path);
        built += 1;
    }
    return copied;
}

fn freeComponentRequests(gpa: std.mem.Allocator, requests: []const ComponentRequest) void {
    freeRequestPaths(gpa, requests);
}

fn copyComponentRequests(gpa: std.mem.Allocator, requests: []const ComponentRequest) ![]ComponentRequest {
    return copyRequestPaths(ComponentRequest, gpa, requests);
}

fn freeTypeRequests(gpa: std.mem.Allocator, requests: []const TypeRequest) void {
    freeRequestPaths(gpa, requests);
}

fn copyTypeRequests(gpa: std.mem.Allocator, requests: []const TypeRequest) ![]TypeRequest {
    return copyRequestPaths(TypeRequest, gpa, requests);
}

fn hashTypeRequests(h: *std.hash.Wyhash, requests: []const TypeRequest) void {
    h.update(std.mem.asBytes(&requests.len));
    for (requests) |request| {
        std.hash.autoHash(h, request.parameter);
        h.update(std.mem.asBytes(&request.path.len));
        for (request.path) |step| hashProjection(h, step);
    }
}

fn typeRequestsEqual(a: []const TypeRequest, b: []const TypeRequest) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if (!std.meta.eql(left.parameter, right.parameter) or left.path.len != right.path.len) return false;
        for (left.path, right.path) |x, y| if (!std.meta.eql(x, y)) return false;
    }
    return true;
}

fn typeRequestLess(_: void, a: TypeRequest, b: TypeRequest) bool {
    if (a.parameter.owner != b.parameter.owner) return a.parameter.owner.index() < b.parameter.owner.index();
    if (a.parameter.ordinal != b.parameter.ordinal) return a.parameter.ordinal < b.parameter.ordinal;
    if (a.parameter.kind != b.parameter.kind) return a.parameter.kind == .written;
    return componentRequestLess({}, .{ .parameter = 0, .path = a.path }, .{ .parameter = 0, .path = b.path });
}

/// Borrowed only while instantiate constructs symbols. Neither this context
/// nor its scratch name cache is retained by the finished instance table.
const TypeRequestOwnerNames = struct {
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    names: std.AutoHashMapUnmanaged(DeclId, []const u8) = .empty,

    fn deinit(self: *TypeRequestOwnerNames, gpa: std.mem.Allocator) void {
        var names = self.names.valueIterator();
        while (names.next()) |name| gpa.free(name.*);
        self.names.deinit(gpa);
    }

    fn declaration(self: *TypeRequestOwnerNames, gpa: std.mem.Allocator, typing: *const Typing, owner: DeclId) ![]const u8 {
        if (self.names.get(owner)) |name| return name;
        var text: std.ArrayList(u8) = .empty;
        errdefer text.deinit(gpa);
        try typecheck.appendDeclarationName(gpa, &text, self.program, self.resolution, typing, owner);
        const name = try text.toOwnedSlice(gpa);
        errdefer gpa.free(name);
        try self.names.put(gpa, owner, name);
        return name;
    }

    fn scope(self: *TypeRequestOwnerNames, body: types_mod.BodyOrigin, pool: *Typing.Builder) TypeRequestSymbolScope {
        const view = pool.view();
        const typing = &view;
        const own: DeclId = switch (body) {
            .declaration => |decl| decl,
            .closure => |closure| typing.closureOf(closure).enclosing,
            .constructor => |constructor| constructor.enclosing,
            else => .none,
        };
        const parameters = typecheck.bodyParametersOf(&self.program.ast, self.resolution, typing, own);
        return .{ .own = own, .enclosing = parameters.owner, .provided = parameters.provided, .names = self, .pool = pool };
    }
};

const TypeRequestSymbolScope = struct {
    pool: ?*Typing.Builder = null,
    own: DeclId = .none,
    enclosing: DeclId = .none,
    provided: bool = false,
    names: ?*TypeRequestOwnerNames = null,

    fn name(self: TypeRequestSymbolScope, gpa: std.mem.Allocator, owner: DeclId) ![]const u8 {
        std.debug.assert(owner != .none);
        if (owner == self.own) return "own";
        if (owner == self.enclosing) return if (self.provided) "trait" else "impl";
        const pool = self.pool orelse @panic("compiler defect: type request owner has no spelling pool");
        const typing = pool.view();
        return (self.names orelse @panic("compiler defect: type request owner has no source naming context")).declaration(gpa, &typing, owner);
    }
};

fn appendTypeRequests(gpa: std.mem.Allocator, out: *std.ArrayList(u8), requests: []const TypeRequest, scope: ?TypeRequestSymbolScope) !void {
    if (requests.len == 0) return;
    const naming = scope orelse @panic("compiler defect: type request signature has no source naming scope");
    // The semantic key keeps typed declaration IDs and its original order.
    // Only presentation is sorted by source-stable owner identity.
    const Named = struct { owner: []const u8, request: TypeRequest };
    const named = try gpa.alloc(Named, requests.len);
    defer gpa.free(named);
    // Relative roles require no type lookup; foreign declaration identities
    // are supplied by the canonical source speller through the scope below.
    for (requests, named) |request, *row| row.* = .{ .owner = try naming.name(gpa, request.parameter.owner), .request = request };
    std.mem.sort(Named, named, {}, struct {
        fn less(_: void, a: Named, b: Named) bool {
            const order = std.mem.order(u8, a.owner, b.owner);
            if (order != .eq) return order == .lt;
            if (a.request.parameter.kind != b.request.parameter.kind) return @intFromEnum(a.request.parameter.kind) < @intFromEnum(b.request.parameter.kind);
            if (a.request.parameter.ordinal != b.request.parameter.ordinal) return a.request.parameter.ordinal < b.request.parameter.ordinal;
            return componentRequestLess({}, .{ .parameter = 0, .path = a.request.path }, .{ .parameter = 0, .path = b.request.path });
        }
    }.less);
    try out.appendSlice(gpa, "!types[");
    for (named) |row| {
        const request = row.request;
        if (request.parameter.kind == .construction) try out.append(gpa, 'h');
        try out.print(gpa, "{d}:{s}:{d}", .{ row.owner.len, row.owner, request.parameter.ordinal });
        try appendRequestPath(gpa, out, request.path);
        try out.append(gpa, ';');
    }
    try out.append(gpa, ']');
}

fn hashProjection(hash: *std.hash.Wyhash, projection: ComponentProjection) void {
    const tag_byte: u8 = @intFromEnum(std.meta.activeTag(projection));
    hash.update(&.{tag_byte});
    switch (projection) {
        .element, .creator_result => {},
        .field => |ordinal| hash.update(std.mem.asBytes(&@as(u32, ordinal.index()))),
        .type_argument => |ordinal| hash.update(std.mem.asBytes(&ordinal)),
        .payload => |part| {
            std.hash.autoHash(hash, part.variant);
            std.hash.autoHash(hash, part.index);
        },
    }
}

fn componentRequestsEqual(a: []const ComponentRequest, b: []const ComponentRequest) bool {
    if (a.len != b.len) return false;
    for (a, b) |left, right| {
        if (left.parameter != right.parameter or left.path.len != right.path.len) return false;
        for (left.path, right.path) |x, y| if (!std.meta.eql(x, y)) return false;
    }
    return true;
}

fn componentRequestLess(_: void, a: ComponentRequest, b: ComponentRequest) bool {
    if (a.parameter != b.parameter) return a.parameter < b.parameter;
    for (a.path[0..@min(a.path.len, b.path.len)], b.path[0..@min(a.path.len, b.path.len)]) |left, right| {
        const x: u128 = switch (left) {
            .element => 0,
            .creator_result => @as(u128, 2) << 64,
            .field => |ordinal| @as(u64, ordinal.index()) * 2 + 1,
            .type_argument => |ordinal| @as(u64, ordinal) * 2 + 2,
            .payload => |part| (@as(u128, 1) << 64) | (@as(u128, @intFromEnum(part.variant)) << 32) | part.index,
        };
        const y: u128 = switch (right) {
            .element => 0,
            .creator_result => @as(u128, 2) << 64,
            .field => |ordinal| @as(u64, ordinal.index()) * 2 + 1,
            .type_argument => |ordinal| @as(u64, ordinal) * 2 + 2,
            .payload => |part| (@as(u128, 1) << 64) | (@as(u128, @intFromEnum(part.variant)) << 32) | part.index,
        };
        if (x != y) return x < y;
    }
    return a.path.len < b.path.len;
}

/// Closed codegen request profiles have their own identity. They describe
/// request behavior only; they never identify owners, storage, or alias sets.
pub const RequestProfileId = enum(u32) {
    none = 0,
    ordinary = 1,
    _,

    fn index(self: @This()) usize {
        std.debug.assert(self != .none);
        return @intFromEnum(self) - 1;
    }
};

const RequestProfiles = struct {
    const Mode = enum { ordinary, requested, unknown };
    const Node = struct {
        logical_type: TypeId,
        mode: Mode,
        fields: std.AutoHashMapUnmanaged(ComponentProjection, RequestProfileId) = .empty,
    };
    nodes: std.MultiArrayList(Node) = .empty,

    fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
        for (self.nodes.items(.fields)) |*fields| fields.deinit(gpa);
        self.nodes.deinit(gpa);
    }

    fn add(self: *@This(), gpa: std.mem.Allocator, ty: TypeId, mode: Mode) !RequestProfileId {
        const id: RequestProfileId = @enumFromInt(std.math.cast(u32, self.nodes.len + 1) orelse return error.OutOfMemory);
        try self.nodes.append(gpa, .{ .logical_type = ty, .mode = mode });
        return id;
    }
};

pub const ProtocolRole = RepresentationFacts.ProtocolRole;

pub const InstanceKey = struct {
    /// Canonical parameter/component order for this concrete logical body.
    /// These bits belong to positions, never to the shared logical TypeIds.
    representations: []const bool = &.{},
    /// Non-ordinary storage at formal positions, sorted by ordinal. The
    /// logical substitutions do not identify these physical conventions.
    parameter_layouts: []const ParameterLayout = &.{},
    component_requests: []const ComponentRequest = &.{},
    type_requests: []const TypeRequest = &.{},
    input_profiles: []const RequestProfileId = &.{},
    creator_results: []const CreatorResultRequest = &.{},
    schema_requests: []const SchemaRequest = &.{},
    body: BodyOrigin,
    args: []const TypeId,
    self_ty: TypeId,
    impl_args: []const TypeId = &.{},

    const ParameterLayout = struct {
        ordinal: u32,
        storage: types_mod.ArrayStorage,

        fn compare(wanted: u32, present: ParameterLayout) std.math.Order {
            return std.math.order(wanted, present.ordinal);
        }

        fn same(left: []const ParameterLayout, right: []const ParameterLayout) bool {
            if (left.len != right.len) return false;
            for (left, right) |a, b| {
                if (a.ordinal != b.ordinal or a.storage != b.storage) return false;
            }
            return true;
        }
    };

    pub fn parameterStorage(self: InstanceKey, ordinal: u32) types_mod.ArrayStorage {
        const index = std.sort.binarySearch(ParameterLayout, self.parameter_layouts, ordinal, ParameterLayout.compare) orelse return .ordinary;
        return self.parameter_layouts[index].storage;
    }

    /// SIMD requests supplement the body, substitutions and physical ABI
    /// that initial discovery has already settled. Unknown channels keep
    /// request settlement until explicitly classified here.
    pub fn hasSuppliedRepresentationInputs(self: InstanceKey) bool {
        inline for (@typeInfo(InstanceKey).@"struct".fields) |field| {
            if (comptime std.mem.eql(u8, field.name, "body") or std.mem.eql(u8, field.name, "args") or std.mem.eql(u8, field.name, "self_ty") or std.mem.eql(u8, field.name, "impl_args") or std.mem.eql(u8, field.name, "parameter_layouts")) continue;
            switch (@typeInfo(field.type)) {
                .pointer => |pointer| {
                    if (comptime pointer.size == .slice) {
                        if (@field(self, field.name).len != 0) return true;
                    } else return true;
                },
                else => return true,
            }
        }
        return false;
    }

    /// What the index files a key under, as one number. Hashed and then
    /// verified, because only the comparison decides that two keys are one.
    fn hash(self: InstanceKey) u64 {
        var h: std.hash.Wyhash = .init(0);
        const tag: u8 = @intFromEnum(std.meta.activeTag(self.body));
        h.update(std.mem.asBytes(&tag));
        const at: u32 = switch (self.body) {
            .declaration => |decl| @intCast(decl.index()),
            .closure => |closure| @intCast(closure.index()),
            .closure_release => |closure| @intFromEnum(closure),
            .constructor => |constructor| @intFromEnum(constructor.id),
            .erased_entry => |entry| @intFromEnum(entry.callable) ^ (@intFromEnum(entry.signature) << 16),
            .erased_settle => |callable| @intFromEnum(callable),
            .built_in => |at| @as(u32, @intCast(at.member.index())) ^ (@intFromEnum(at.receiver) << 16),
        };
        h.update(std.mem.asBytes(&at));
        h.update(std.mem.asBytes(&self.args.len));
        for (self.args) |a| {
            const v: u32 = @intFromEnum(a);
            h.update(std.mem.asBytes(&v));
        }
        const held: u32 = @intFromEnum(self.self_ty);
        h.update(std.mem.asBytes(&held));
        h.update(std.mem.asBytes(&self.impl_args.len));
        h.update(std.mem.sliceAsBytes(self.impl_args));
        h.update(std.mem.asBytes(&self.representations.len));
        for (self.representations) |mode| {
            const byte: u8 = @intFromBool(mode);
            h.update(&.{byte});
        }
        h.update(std.mem.asBytes(&self.parameter_layouts.len));
        for (self.parameter_layouts) |layout| std.hash.autoHash(&h, layout);
        h.update(std.mem.asBytes(&self.component_requests.len));
        for (self.component_requests) |request| {
            h.update(std.mem.asBytes(&request.parameter));
            h.update(std.mem.asBytes(&request.path.len));
            for (request.path) |step| hashProjection(&h, step);
        }
        hashTypeRequests(&h, self.type_requests);
        h.update(std.mem.asBytes(&self.creator_results.len));
        for (self.creator_results) |request| {
            h.update(std.mem.asBytes(&request.path.len));
            for (request.path) |step| hashProjection(&h, step);
        }
        h.update(std.mem.asBytes(&self.schema_requests.len));
        for (self.schema_requests) |request| {
            std.hash.autoHash(&h, request.input);
            h.update(std.mem.asBytes(&request.path.len));
            for (request.path) |step| hashProjection(&h, step);
        }
        h.update(std.mem.asBytes(&self.input_profiles.len));
        h.update(std.mem.sliceAsBytes(self.input_profiles));
        return h.final();
    }

    fn eql(self: InstanceKey, other: InstanceKey) bool {
        return std.meta.eql(self.body, other.body) and
            self.self_ty == other.self_ty and
            std.mem.eql(TypeId, self.args, other.args) and
            std.mem.eql(TypeId, self.impl_args, other.impl_args) and
            std.mem.eql(bool, self.representations, other.representations) and
            ParameterLayout.same(self.parameter_layouts, other.parameter_layouts) and
            componentRequestsEqual(self.component_requests, other.component_requests) and
            typeRequestsEqual(self.type_requests, other.type_requests) and
            std.mem.eql(RequestProfileId, self.input_profiles, other.input_profiles) and creatorResultsEqual(self.creator_results, other.creator_results) and schemaRequestsEqual(self.schema_requests, other.schema_requests);
    }
};

test "callable instance keys distinguish all columnar parameter layouts" {
    const base: InstanceKey = .{ .body = .{ .declaration = .at(0) }, .args = &.{}, .self_ty = .poison };
    var fixed = base;
    fixed.parameter_layouts = &.{.{ .ordinal = 1, .storage = .columnar }};
    var borrowed = base;
    borrowed.parameter_layouts = &.{.{ .ordinal = 1, .storage = .columnar_range }};
    var owned = base;
    owned.parameter_layouts = &.{.{ .ordinal = 1, .storage = .columnar_vec }};
    var mixed = base;
    mixed.parameter_layouts = &.{
        .{ .ordinal = 0, .storage = .columnar_range },
        .{ .ordinal = 2, .storage = .columnar_vec },
        .{ .ordinal = 9, .storage = .columnar },
    };
    try std.testing.expectEqual(types_mod.ArrayStorage.columnar_range, mixed.parameterStorage(0));
    try std.testing.expectEqual(types_mod.ArrayStorage.ordinary, mixed.parameterStorage(1));
    try std.testing.expectEqual(types_mod.ArrayStorage.columnar_vec, mixed.parameterStorage(2));
    try std.testing.expectEqual(types_mod.ArrayStorage.columnar, mixed.parameterStorage(9));
    try std.testing.expect(!mixed.hasSuppliedRepresentationInputs());
    for ([_]InstanceKey{ fixed, borrowed, owned }, 0..) |left, index| {
        for ([_]InstanceKey{ fixed, borrowed, owned }, 0..) |right, other| {
            try std.testing.expectEqual(index == other, left.eql(right));
            try std.testing.expectEqual(index == other, left.hash() == right.hash());
        }
    }
}

/// Each `extern` declaration repeating an earlier one's symbol, and that
/// earlier declaration, as the checker settled them.
const ExternSymbols = std.AutoHashMapUnmanaged(DeclId, DeclId);

const no_extern_symbols: ExternSymbols = .empty;
const RepresentationMap = std.AutoHashMapUnmanaged(InstanceId, *RepresentationFacts.Facts);
const no_representation_facts: RepresentationMap = .empty;

/// The body a key names. Every `extern` declaration of one symbol names the
/// one function the runtime provides, so each is keyed as the first
/// declaration of its symbol and all of them share one instance.
fn keyedBody(externs: *const ExternSymbols, body: BodyOrigin) BodyOrigin {
    return switch (body) {
        .declaration => |decl| .{ .declaration = externs.get(decl) orelse decl },
        .closure, .closure_release, .constructor, .erased_entry, .erased_settle, .built_in => body,
    };
}

const ArrayExpressionLayouts = std.AutoHashMapUnmanaged(ExprId, types_mod.ArrayStorage);

/// One discovered instance: its identity, and the symbol derived from it.
pub const Instance = struct {
    key: InstanceKey,
    /// Discovery holds the base spelling until it publishes profile variants.
    name: []const u8,
    array_result: types_mod.ArrayStorage = .ordinary,
    /// Physical facts shared by the SIMD variants of this logical instance.
    array_value_layouts: ?*const ArrayExpressionLayouts = null,
};

/// A position in the instance set, in first-discovery order.
pub const InstanceId = @import("ids.zig").InstanceId;

/// The finished instance set, and the one way a later pass reaches it.
///
/// Immutable by shape rather than by promise: this view holds no interner, so
/// a consumer holding it can ask which instances exist and cannot cause one
/// to. Lowering resolves keys through this view rather than the instance
/// builder; missing required keys are compiler defects.
/// Stable ownership for per-input schema question identities. The contexts
/// contain only logical body identity, copied once per distinct context; they
/// do not contain value origins, modes, or borrowed normalizer data.
const RequestSchemaInputs = struct {
    const ContextId = enum(u32) {
        _,
        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const QuestionId = enum(u32) {
        _,
        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const InputId = RepresentationFacts.SchemaInputId;
    const ContextHash = struct {
        pub fn hash(_: @This(), key: InstanceKey) u64 {
            return key.hash();
        }
        pub fn eql(_: @This(), first: InstanceKey, second: InstanceKey) bool {
            return first.eql(second);
        }
    };
    const QuestionKey = struct {
        owner: ContextId,
        input: u32,
        formal: ContextId,
        formal_input: u32,
        schema: bool,
    };
    const Question = struct { key: QuestionKey, ports: std.ArrayList(InputId) = .empty };
    const PortKey = struct { question: QuestionId, parameter: RepresentationFacts.TypeParameterKey };
    const Port = struct { key: PortKey, ty: TypeId, arguments_only: bool };
    contexts: std.ArrayList(InstanceKey) = .empty,
    context_index: std.HashMapUnmanaged(InstanceKey, ContextId, ContextHash, std.hash_map.default_max_load_percentage) = .empty,
    questions: std.ArrayList(Question) = .empty,
    question_index: std.AutoHashMapUnmanaged(QuestionKey, QuestionId) = .empty,
    ports: std.ArrayList(Port) = .empty,
    port_index: std.AutoHashMapUnmanaged(PortKey, InputId) = .empty,

    fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
        for (self.contexts.items) |key| {
            gpa.free(key.args);
            gpa.free(key.impl_args);
        }
        self.contexts.deinit(gpa);
        self.context_index.deinit(gpa);
        for (self.questions.items) |*question| question.ports.deinit(gpa);
        self.questions.deinit(gpa);
        self.question_index.deinit(gpa);
        self.ports.deinit(gpa);
        self.port_index.deinit(gpa);
    }

    fn internContext(self: *@This(), gpa: std.mem.Allocator, source: InstanceKey) !ContextId {
        // Reuse the instance key's single identity implementation with its
        // representation channels absent. This is a logical namespace only.
        const key: InstanceKey = .{ .body = source.body, .args = source.args, .self_ty = source.self_ty, .impl_args = source.impl_args };
        const entry = try self.context_index.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.context_index.remove(key);
        const args = try gpa.dupe(TypeId, key.args);
        errdefer gpa.free(args);
        const impl_args = try gpa.dupe(TypeId, key.impl_args);
        errdefer gpa.free(impl_args);
        const id: ContextId = @enumFromInt(std.math.cast(u32, self.contexts.items.len) orelse return error.OutOfMemory);
        const owned: InstanceKey = .{ .body = key.body, .args = args, .self_ty = key.self_ty, .impl_args = impl_args };
        try self.contexts.append(gpa, owned);
        entry.key_ptr.* = owned;
        entry.value_ptr.* = id;
        return id;
    }

    fn internQuestion(self: *@This(), gpa: std.mem.Allocator, key: QuestionKey) !QuestionId {
        const entry = try self.question_index.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.question_index.remove(key);
        const id: QuestionId = @enumFromInt(std.math.cast(u32, self.questions.items.len) orelse return error.OutOfMemory);
        try self.questions.append(gpa, .{ .key = key });
        entry.value_ptr.* = id;
        return id;
    }

    fn internPort(self: *@This(), gpa: std.mem.Allocator, question: QuestionId, parameter: RepresentationFacts.TypeParameterKey, ty: TypeId, arguments_only: bool) !InputId {
        const key: PortKey = .{ .question = question, .parameter = parameter };
        const entry = try self.port_index.getOrPut(gpa, key);
        if (entry.found_existing) {
            const before = self.ports.items[entry.value_ptr.index()];
            std.debug.assert(before.ty == ty and before.arguments_only == arguments_only);
            return entry.value_ptr.*;
        }
        errdefer _ = self.port_index.remove(key);
        const id: InputId = @enumFromInt(std.math.cast(u32, self.ports.items.len) orelse return error.OutOfMemory);
        const output = &self.questions.items[question.index()].ports;
        try output.ensureUnusedCapacity(gpa, 1);
        try self.ports.append(gpa, .{ .key = key, .ty = ty, .arguments_only = arguments_only });
        output.appendAssumeCapacity(id);
        entry.value_ptr.* = id;
        return id;
    }
};

pub const GpuRowSubmission = struct {
    submit_columns: DeclId,
    inputs: [2]types_mod.FieldOrdinal,
    slice_types: [2]TypeId,
    arguments: [3]TypeId,
    scalar_signature: TypeId,

    const Fields = struct {
        first: ?types_mod.FieldOrdinal = null,
        second: ?types_mod.FieldOrdinal = null,
        too_many: bool = false,

        fn note(self: *Fields, field: types_mod.FieldOrdinal) void {
            if (self.first == field or self.second == field) return;
            if (self.first == null) self.first = field else if (self.second == null) self.second = field else self.too_many = true;
        }

        fn ordered(self: Fields) ?[2]types_mod.FieldOrdinal {
            if (self.too_many) return null;
            const first = self.first orelse return null;
            const second = self.second orelse return null;
            return if (first.index() < second.index()) .{ first, second } else .{ second, first };
        }
    };
};

const GpuRowSubmissions = std.AutoHashMapUnmanaged(ExprId, GpuRowSubmission);
const empty_gpu_row_submissions: GpuRowSubmissions = .empty;

pub const InstanceTable = struct {
    gpu_row_submissions: *const GpuRowSubmissions = &empty_gpu_row_submissions,
    representation_facts: *const RepresentationMap = &no_representation_facts,
    representation_graph: ?*const RepresentationFacts.Graph = null,

    instances: []const Instance,
    keyed: *const Chain(.newest_first),
    release_plans: *const std.AutoHashMapUnmanaged(InstanceId, ClosureReleasePlan),
    implementation_rows: []const types_mod.Implementation,
    zeroed_allocator: DeclId = .none,
    extern_symbols: *const ExternSymbols = &no_extern_symbols,
    /// The complete pool discovery settled keys through. It is a read-only
    /// view over the sealed pool, whose ownership transfers to emission.
    typing: Typing = .{
        .pool = &.{},
        .variants = .empty,
        .fields = .empty,
        .expr_types = &.{},
        .binding_types = .empty,
        .decl_returns = .empty,
    },

    pub fn factsFor(self: *const InstanceTable, id: InstanceId) ?*const RepresentationFacts.Facts {
        return self.representation_facts.get(id);
    }

    pub fn arrayValueLayout(self: *const InstanceTable, instance: InstanceId, expression: ExprId) ?types_mod.ArrayStorage {
        const values = self.instances[instance.index()].array_value_layouts orelse return null;
        return values.get(expression);
    }

    pub fn modeFor(self: *const InstanceTable, instance: InstanceId, expression: ExprId) bool {
        return self.modeAt(instance, expression, null);
    }

    pub fn modeAt(self: *const InstanceTable, instance: InstanceId, expression: ExprId, placement: ?@import("../ownership/cfg.zig").Placement) bool {
        const facts = self.factsFor(instance) orelse
            @panic("compiler defect: representation instance was not discovered");
        std.debug.assert(facts.state == .sealed);
        // An absent published graph is the checked ordinary source route.
        const graph = self.representation_graph orelse return false;
        if (placement) |site| {
            const fact = facts.placed_expressions.get(.{ .expression = expression, .placement = site }) orelse
                @panic("compiler defect: placed SIMD expression fact was not discovered");
            std.debug.assert(facts.state == .sealed);
            return graph.qualified(fact);
        }
        return facts.expressionMode(graph, expression);
    }

    pub fn erasedClosureTarget(self: *const InstanceTable, instance: InstanceId) ?InstanceId {
        const facts = self.factsFor(instance) orelse return null;
        std.debug.assert(facts.state == .sealed);
        return facts.erased_callable;
    }

    pub fn protocolAt(self: *const InstanceTable, instance: InstanceId, head: ExprId, placement: ?@import("../ownership/cfg.zig").Placement, role: ProtocolRole) ?InstanceId {
        const facts = self.factsFor(instance) orelse return null;
        std.debug.assert(facts.state == .sealed);
        const site = if (self.representation_graph == null) null else placement;
        const selected = facts.protocol_calls.get(.{ .expression = head, .placement = site, .role = role }) orelse return null;
        return selected.callee;
    }

    pub fn callAt(self: *const InstanceTable, instance: InstanceId, expression: ExprId, placement: ?@import("../ownership/cfg.zig").Placement) ?InstanceId {
        const facts = self.factsFor(instance) orelse return null;
        std.debug.assert(facts.state == .sealed);
        // Physical discovery selects one layout for the source call. Only
        // the execution-request graph publishes targets per cleanup placement.
        if (self.representation_graph != null) {
            if (placement) |site| return facts.placed_calls.get(.{ .expression = expression, .placement = site });
        }
        return facts.calls.get(expression);
    }

    /// Reads the concrete choice retained by checking or discovery. An absent row is a
    /// diagnosed missing implementation; an absent key is a broken handoff.
    pub fn selectedImplementation(self: *const InstanceTable, trait: DeclId, args: []const TypeId, receiver: TypeId) ?types_mod.Implementation {
        const choice = self.selectedChoice(trait, args, receiver);
        const id = choice.declaredImplementation() orelse return null;
        return self.implementation_rows[id.index()];
    }

    pub fn selectedChoice(self: *const InstanceTable, trait: DeclId, args: []const TypeId, receiver: TypeId) types_mod.ImplementationChoice {
        return self.typing.implementation_selections.choiceOf(trait, args, receiver) orelse
            @panic("compiler defect: implementation choice was not discovered");
    }

    pub fn selectedReceiver(self: *const InstanceTable, trait: DeclId, args: []const TypeId, receiver: TypeId) TypeId {
        return self.typing.implementation_selections.receiverOf(trait, args, receiver) orelse
            @panic("compiler defect: implementation receiver was not discovered");
    }

    pub fn selectedArguments(self: *const InstanceTable, trait: DeclId, args: []const TypeId, receiver: TypeId) []const TypeId {
        return (self.typing.implementation_selections.choiceOf(trait, args, receiver) orelse
            @panic("compiler defect: implementation arguments were not discovered")).impl_args;
    }

    pub fn lookup(
        self: *const InstanceTable,
        decl: DeclId,
        args: []const TypeId,
        self_ty: TypeId,
        impl_args: []const TypeId,
    ) ?InstanceId {
        return self.lookupBody(.{ .declaration = decl }, args, self_ty, impl_args);
    }

    pub fn lookupClosure(self: *const InstanceTable, pool: *const Typing.Builder, closure: types_mod.ClosureType) ?InstanceId {
        const key = closureKey(pool, closure);
        return self.lookupBody(key.body, key.args, key.self_ty, key.impl_args);
    }

    test "lookupClosure finds the one instance a closure type runs as" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const source: @import("../support/source.zig").Source = .{ .path = "closures.lin", .text =
            \\trait Weighed {
            \\    fn weight(self: Self) -> UInt8
            \\    fn doubled(self: Self) -> UInt8 {
            \\        let twice = [self] |n: UInt8| self.weight() * n
            \\        twice(2)
            \\    }
            \\}
            \\@copyable
            \\struct Crate { kilos: UInt8 }
            \\@copyable
            \\struct Sack { grams: UInt8 }
            \\impl Weighed for Crate { fn weight(self: Self) -> UInt8 { self.kilos } }
            \\impl Weighed for Sack { fn weight(self: Self) -> UInt8 { self.grams } }
            \\fn main() -> UInt8 { Crate { kilos = 1 }.doubled() + Sack { grams = 2 }.doubled() }
        };
        var interner: @import("../support/interner.zig").Interner = .empty;
        var sink = Sink.init(gpa);
        const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
        var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
        var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
        var typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
        var disposals = try @import("../ownership/check.zig").checkTree(gpa, &resolved, &typing, &sink);
        defer disposals.deinit(gpa);
        var instances = try instantiate(gpa, &resolved.expanded, &resolved.resolution, &typing, &disposals, &sink, .program);
        defer instances.deinit();
        try testing.expectEqual(@as(u32, 0), sink.error_count);
        const table = instances.table();

        var closure_instances: usize = 0;
        for (0..table.count()) |at| {
            if (table.get(.at(@intCast(at))).key.body == .closure) closure_instances += 1;
        }
        // One closure body, run at each of the two `Self` types.
        try testing.expectEqual(@as(usize, 2), closure_instances);

        var found = [_]?InstanceId{ null, null };
        var hits: usize = 0;
        for (instances.pool.pool.items) |ty| switch (ty) {
            .closure => |closure| {
                const id = table.lookupClosure(&instances.pool, closure) orelse continue;
                const key = table.get(id).key;
                try testing.expectEqual(closure.closure, key.body.closure);
                try testing.expectEqual(closure.self_ty, key.self_ty);
                if (found[0] == null or found[0].? == id) found[0] = id else found[1] = id;
                hits += 1;
            },
            else => {},
        };
        try testing.expect(hits >= 2);
        try testing.expect(found[1] != null and found[0].? != found[1].?);
    }

    pub fn lookupConstructor(self: *const InstanceTable, constructor: types_mod.ConstructorBody, args: []const TypeId, self_ty: TypeId, impl_args: []const TypeId) ?InstanceId {
        return self.lookupBody(.{ .constructor = constructor }, args, self_ty, impl_args);
    }

    pub fn lookupBody(self: *const InstanceTable, body: BodyOrigin, args: []const TypeId, self_ty: TypeId, impl_args: []const TypeId) ?InstanceId {
        const key: InstanceKey = .{ .body = keyedBody(self.extern_symbols, body), .args = args, .self_ty = self_ty, .impl_args = impl_args };
        var run = self.keyed.walk(key.hash());
        while (run.next()) |i| {
            if (self.instances[i].key.eql(key)) return InstanceId.at(i);
        }
        return null;
    }

    pub fn get(self: *const InstanceTable, id: InstanceId) Instance {
        return self.instances[id.index()];
    }

    /// Positive, canonical compile-time type requests for this retained
    /// instance. Empty means no demanded type-argument request. The slice and
    /// each path borrow the owning Instantiation, so retained consumers copy.
    pub fn typeRequests(self: *const InstanceTable, id: InstanceId) []const TypeRequest {
        return self.instances[id.index()].key.type_requests;
    }

    pub fn count(self: *const InstanceTable) u32 {
        return @intCast(self.instances.len);
    }
};

/// Builds the set during discovery. The only interner there is: everything
/// downstream sees the `InstanceTable` view, so growth ends where this ends.
const InstanceReferences = struct { start: u32, end: u32 };

const InstanceExpression = struct { instance: InstanceId, expr: ExprId };

/// Find the collection behind a whole-row observation. Recognize only the
/// built-in array subscript and the standard library's row collections.
fn columnarRowBase(ast: *const Ast, typing: *const Typing, pool: *Typing.Builder, scope: types_mod.Instantiation, operand: ExprId, growable: bool) !?ExprId {
    if (operand == .none) return null;
    const row = ast.withoutGroups(operand);
    if (ast.exprTag(row) != .index or typing.call_index.rangePlaceOf(typing, row) != null) return null;
    const projected = typing.call_index.projectionOf(typing, row) != null;
    if (projected and !growable) return null;
    const base = ast.binary(row).lhs;
    const held = try scope.through(pool, typing.exprType(base));
    const types = pool.view();
    const receiver = types.observedReceiver(held).receiver;
    const element = if (projected) element: {
        const collection = types.collectionOf(receiver) orelse return null;
        break :element collection.row;
    } else if (pool.get(receiver) == .array)
        pool.get(receiver).array.element
    else
        return null;
    const row_type = pool.get(element);
    if (row_type != .struct_ or row_type.struct_.ownership_policy != .copyable) return null;
    return if (element == try scope.through(pool, typing.exprType(row))) base else null;
}

const ArrayStorageUse = struct {
    at: ExprId,
    array: ExprId,
    required: types_mod.ArrayStorage = .ordinary,
    kind: enum { row_slice, row_observation, row_walk, callable_abi, field, element, variant_payload, newtype_base, capture },
};

/// Observed pass-owned work, not a promise of a zero-cost ordinary path.
/// The counts include scratch values/patterns before final publication.
const RequestWork = if (@import("builtin").is_test) struct {
    values: usize = 0,
    body_values: usize = 0,
    bounded_source_domain: bool = false,
    type_patterns: usize = 0,
    normalized_type_uses: usize = 0,
    type_inputs: usize = 0,
    ancestry_queries: usize = 0,
    ancestry_work: usize = 0,
    ancestry_keys: usize = 0,
    ancestry_nodes: usize = 0,
    view_nodes: usize = 0,
    view_queries: usize = 0,
    view_edges: usize = 0,
    view_seed_steps: usize = 0,
    schema_paths: usize = 0,
    schema_sources: usize = 0,
    schema_steps: usize = 0,
    projection_events: usize = 0,
    unique_projections: usize = 0,
    incident_visits: usize = 0,
    max_degree: usize = 0,
    transport_edges: usize = 0,
} else void;

pub const TableBuilder = struct {
    gpa: std.mem.Allocator,
    /// Pass-local symbol context, cleared before returning the instance set.
    request_owner_names: ?*TypeRequestOwnerNames = null,
    array_value_layout_arena: std.heap.ArenaAllocator,
    instances: std.ArrayList(Instance) = .empty,
    /// Actual checked logical-body walks, retained for focused cost evidence.
    discovery_visits: usize = 0,
    gpu_submit_rows: DeclId = .none,
    gpu_submit_vector_rows: DeclId = .none,
    gpu_submit_view_rows: DeclId = .none,
    gpu_submit_columns: DeclId = .none,
    gpu_row_fields: ?std.AutoHashMapUnmanaged(BindingId, GpuRowSubmission.Fields) = null,
    gpu_row_submissions: GpuRowSubmissions = .empty,
    /// Concrete request variants actually constructed, before publication.
    request_contexts_created: usize = 0,
    request_work: RequestWork = if (@import("builtin").is_test) .{} else {},
    roots: std.AutoHashMapUnmanaged(InstanceId, void) = .empty,
    reference_targets: std.ArrayList(InstanceId) = .empty,
    reference_ranges: std.ArrayList(InstanceReferences) = .empty,
    representation_facts: RepresentationMap = .empty,
    representation_graph: ?RepresentationFacts.Graph = null,
    reaches_physical_result: bool = false,
    has_growable_construction: bool = false,
    array_storage_uses: std.AutoHashMapUnmanaged(InstanceId, std.ArrayList(ArrayStorageUse)) = .empty,
    fixed_generic_calls: std.AutoHashMapUnmanaged(InstanceExpression, void) = .empty,
    request_profiles: RequestProfiles = .{},
    schema_inputs: RequestSchemaInputs = .{},

    /// Which entries carry each key, so interning is a walk of one chain
    /// rather than of everything discovered so far.
    keyed: Chain(.newest_first) = .empty,
    release_plans: std.AutoHashMapUnmanaged(InstanceId, ClosureReleasePlan) = .empty,
    implementation_rows: []const types_mod.Implementation = &.{},
    /// The trusted zeroed allocation producer; it remains an ordinary call.
    zeroed_allocator: DeclId = .none,
    extern_symbols: *const ExternSymbols = &no_extern_symbols,
    /// The two formatting traits and members interpolation discovery selects.
    /// They belong to the compilation, so every reached instance reads this
    /// one index rather than scanning all declarations again.
    formatting: ?FormattingDecls = null,
    /// A laid-out interpolation value renders through these library
    /// functions, found once for the same reason.
    layouts: ?LayoutDecls = null,

    pub fn init(gpa: std.mem.Allocator) TableBuilder {
        return .{ .gpa = gpa, .array_value_layout_arena = .init(gpa) };
    }

    pub fn deinit(self: *TableBuilder) void {
        self.roots.deinit(self.gpa);
        if (self.gpu_row_fields) |*fields| fields.deinit(self.gpa);
        self.gpu_row_submissions.deinit(self.gpa);
        self.reference_targets.deinit(self.gpa);
        self.reference_ranges.deinit(self.gpa);
        for (self.instances.items) |i| {
            self.gpa.free(i.key.args);
            self.gpa.free(i.key.impl_args);
            self.gpa.free(i.key.representations);
            self.gpa.free(i.key.parameter_layouts);
            self.gpa.free(i.key.input_profiles);
            freeRequestPaths(self.gpa, i.key.creator_results);
            freeRequestPaths(self.gpa, i.key.schema_requests);
            freeComponentRequests(self.gpa, i.key.component_requests);
            freeTypeRequests(self.gpa, i.key.type_requests);
            self.gpa.free(i.name);
        }
        var plans = self.release_plans.valueIterator();
        while (plans.next()) |plan| self.gpa.free(plan.calls);
        self.release_plans.deinit(self.gpa);
        var fact_rows = self.representation_facts.valueIterator();
        while (fact_rows.next()) |row| {
            row.*.deinit(self.gpa);
            self.gpa.destroy(row.*);
        }
        self.representation_facts.deinit(self.gpa);
        var storage_uses = self.array_storage_uses.valueIterator();
        while (storage_uses.next()) |sites| sites.deinit(self.gpa);
        self.array_storage_uses.deinit(self.gpa);
        self.fixed_generic_calls.deinit(self.gpa);
        self.array_value_layout_arena.deinit();
        if (self.representation_graph) |*graph| graph.deinit();
        self.request_profiles.deinit(self.gpa);
        self.schema_inputs.deinit(self.gpa);
        self.instances.deinit(self.gpa);
        self.keyed.deinit(self.gpa);
    }

    /// The id a key names, claiming one where it was never asked for before.
    ///
    /// A new key owns one spelling. Its supplied trait arguments are settled
    /// while spelling that first instance; another request for the same
    /// canonical key reads the retained answer without touching the pool.
    pub fn intern(
        self: *TableBuilder,
        requested: InstanceKey,
        program: *const ExpandedProgram,
        pool: *Typing.Builder,
    ) !struct { id: InstanceId, fresh: bool } {
        var key = requested;
        key.body = keyedBody(self.extern_symbols, requested.body);
        // Opaque foreign declarations have one ABI and no source body to
        // specialize; their unknown derived modes do not enter identity.
        if (key.body == .declaration and program.ast.declIsExtern(key.body.declaration)) {
            key.representations = &.{};
            std.debug.assert(key.parameter_layouts.len == 0);
            key.component_requests = &.{};
            key.type_requests = &.{};
            key.input_profiles = &.{};
            key.creator_results = &.{};
            key.schema_requests = &.{};
        }
        const filed = key.hash();
        var run = self.keyed.walk(filed);
        while (run.next()) |i| {
            if (self.instances.items[i].key.eql(key)) {
                return .{ .id = InstanceId.at(i), .fresh = false };
            }
        }

        // Copy before spelling: settling supplied arguments can grow the
        // type pool, which may own the request's argument slice.
        const owned = try self.gpa.dupe(TypeId, key.args);
        errdefer self.gpa.free(owned);
        const owned_impl = try self.gpa.dupe(TypeId, key.impl_args);
        errdefer self.gpa.free(owned_impl);
        const owned_modes = try self.gpa.dupe(bool, key.representations);
        errdefer self.gpa.free(owned_modes);
        const owned_layouts = try self.gpa.dupe(InstanceKey.ParameterLayout, key.parameter_layouts);
        errdefer self.gpa.free(owned_layouts);
        const owned_schema_requests = try copyRequestPaths(SchemaRequest, self.gpa, key.schema_requests);
        errdefer freeRequestPaths(self.gpa, owned_schema_requests);
        const owned_creator_results = try copyRequestPaths(CreatorResultRequest, self.gpa, key.creator_results);
        errdefer freeRequestPaths(self.gpa, owned_creator_results);
        const owned_profiles = try self.gpa.dupe(RequestProfileId, key.input_profiles);
        errdefer self.gpa.free(owned_profiles);
        const owned_components = try copyComponentRequests(self.gpa, key.component_requests);
        errdefer freeComponentRequests(self.gpa, owned_components);
        const owned_type_requests = try copyTypeRequests(self.gpa, key.type_requests);
        errdefer freeTypeRequests(self.gpa, owned_type_requests);
        const request_scope: ?TypeRequestSymbolScope = if (owned_type_requests.len == 0) null else scope: {
            const names = self.request_owner_names orelse @panic("compiler defect: type requests outside source instance discovery");
            break :scope names.scope(key.body, pool);
        };
        var name = switch (key.body) {
            .declaration => |decl| try symbolFor(self.gpa, &program.ast, program, decl, owned, pool, key.self_ty, owned_impl, owned_modes, owned_components, owned_type_requests, request_scope),
            .closure => |closure| try symbolForGenerated(self.gpa, .lambda, .{ .closure = closure }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .closure_release => |closure| try symbolForGenerated(self.gpa, .closure_release, .{ .type = closure }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .constructor => |constructor| try symbolForGenerated(self.gpa, .constructor, .{ .constructor = constructor.id }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .erased_entry => |entry| try symbolForGenerated(self.gpa, .closure_entry, .{ .type = entry.callable }, &.{entry.signature}, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .erased_settle => |callable| try symbolForGenerated(self.gpa, .closure_settle, .{ .type = callable }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .built_in => |built_in| try symbolForGenerated(self.gpa, .built_in, .{ .member = .{ .program = program, .trait = built_in.trait, .member = built_in.member } }, &.{built_in.receiver}, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
        };
        errdefer self.gpa.free(name);
        if (owned_layouts.len != 0 or owned_creator_results.len != 0 or owned_schema_requests.len != 0) {
            var profile_name: std.ArrayList(u8) = .empty;
            defer profile_name.deinit(self.gpa);
            try profile_name.appendSlice(self.gpa, name);
            if (owned_layouts.len != 0) {
                try profile_name.appendSlice(self.gpa, "!soa[");
                for (owned_layouts, 0..) |layout, i| {
                    if (i != 0) try profile_name.append(self.gpa, ',');
                    const suffix = switch (layout.storage) {
                        .ordinary => unreachable,
                        .columnar => "",
                        .columnar_range => ".range",
                        .columnar_vec => ".vec",
                    };
                    try profile_name.print(self.gpa, "{d}{s}", .{ layout.ordinal, suffix });
                }
                try profile_name.append(self.gpa, ']');
            }
            try appendCreatorResults(self.gpa, &profile_name, owned_creator_results);
            try appendSchemaRequests(self.gpa, &profile_name, owned_schema_requests);
            var bounded: std.ArrayList(u8) = .empty;
            errdefer bounded.deinit(self.gpa);
            try symbol_names.appendBounded(self.gpa, &bounded, profile_name.items);
            const complete = try bounded.toOwnedSlice(self.gpa);
            self.gpa.free(name);
            name = complete;
        }
        const claimed: u32 = @intCast(self.instances.items.len);
        try self.instances.append(self.gpa, .{
            .key = .{ .body = key.body, .args = owned, .self_ty = key.self_ty, .impl_args = owned_impl, .representations = owned_modes, .parameter_layouts = owned_layouts, .component_requests = owned_components, .type_requests = owned_type_requests, .input_profiles = owned_profiles, .creator_results = owned_creator_results, .schema_requests = owned_schema_requests },
            .name = name,
        });
        errdefer _ = self.instances.pop();
        try self.keyed.note(self.gpa, filed, claimed);
        return .{ .id = InstanceId.at(claimed), .fresh = true };
    }

    /// The finished view. The builder still owns the memory; nothing about the
    /// view can grow it.
    pub fn table(self: *const TableBuilder) InstanceTable {
        return .{ .gpu_row_submissions = &self.gpu_row_submissions, .representation_facts = &self.representation_facts, .representation_graph = if (self.representation_graph) |*graph| graph else null, .instances = self.instances.items, .keyed = &self.keyed, .release_plans = &self.release_plans, .implementation_rows = self.implementation_rows, .zeroed_allocator = self.zeroed_allocator, .extern_symbols = self.extern_symbols };
    }
};

/// The completed discovery and the type pool it completed.
///
/// A consumer reaches instances through `table`, which exposes lookup only,
/// and the pool is sealed when discovery finishes, making every later growth
/// attempt a named compiler defect.
pub const Instantiation = struct {
    builder: TableBuilder,
    pool: Typing.Builder,
    /// Selected case identities only; no retained pointers into resolution.
    case_roots: std.AutoHashMapUnmanaged(DeclId, void) = .empty,

    pub fn deinit(self: *Instantiation) void {
        self.case_roots.deinit(self.builder.gpa);
        self.builder.deinit();
        self.pool.deinit();
    }

    pub fn table(self: *const Instantiation) InstanceTable {
        var view = self.builder.table();
        view.typing = self.pool.view();
        return view;
    }
};

/// Discovers the complete ordered instance set for one compilation.
///
/// Roots are records earlier passes validated: the entry point, a library's
/// root exports, or the test dispatcher calls. Each appended entry is walked
/// exactly once, in first-discovery order. The pool is sealed only after that
/// queue drains, so nothing after this pass can quietly extend the answer.
pub fn instantiate(
    gpa: std.mem.Allocator,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    disposals: *const DisposalPlan,
    sink: *Sink,
    purpose: Purpose,
) !Instantiation {
    return instantiateCases(gpa, program, resolution, typing, disposals, sink, purpose, resolution.tests);
}

/// Select only these validated test/benchmark roots. Ordinary program roots
/// remain defined by purpose; no source checking or resolution is repeated.
pub fn instantiateCases(
    gpa: std.mem.Allocator,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    disposals: *const DisposalPlan,
    sink: *Sink,
    purpose: Purpose,
    cases: []const Resolution.Test,
) !Instantiation {
    return instantiateWithReceipts(gpa, program, resolution, typing, disposals, sink, purpose, cases, if (@import("builtin").is_test) null else {});
}

const ReceiptAllocator = if (@import("builtin").is_test) ?std.mem.Allocator else void;

pub const Test = if (@import("builtin").is_test) struct {
    pub fn instantiateWithReceiptAllocator(
        gpa: std.mem.Allocator,
        program: *const ExpandedProgram,
        resolution: *const Resolution,
        typing: *const Typing,
        disposals: *const DisposalPlan,
        sink: *Sink,
        receipt_allocator: std.mem.Allocator,
    ) !Instantiation {
        return instantiateWithReceipts(gpa, program, resolution, typing, disposals, sink, .program, resolution.tests, receipt_allocator);
    }
} else struct {};

fn instantiateWithReceipts(
    gpa: std.mem.Allocator,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    disposals: *const DisposalPlan,
    sink: *Sink,
    purpose: Purpose,
    cases: []const Resolution.Test,
    receipt_allocator: ReceiptAllocator,
) !Instantiation {
    var out: Instantiation = .{
        .builder = TableBuilder.init(gpa),
        .pool = try Typing.Builder.reopen(gpa, typing),
    };
    errdefer out.deinit();
    out.builder.gpu_submit_rows = program.libraryDeclIn("gpu", "submit_rows") orelse .none;
    out.builder.gpu_submit_vector_rows = program.libraryDeclIn("gpu", "submit_vector_rows") orelse .none;
    out.builder.gpu_submit_view_rows = program.libraryDeclIn("gpu", "submit_view_rows") orelse .none;
    out.builder.gpu_submit_columns = program.libraryDeclIn("gpu", "_submit_uploaded_columns") orelse .none;
    var constructions = typing.columnar_constructions.valueIterator();
    while (constructions.next()) |mode| {
        if (!mode.isGrowableColumnar()) continue;
        out.builder.has_growable_construction = true;
        break;
    }
    if (!out.builder.has_growable_construction) {
        var bindings = typing.columnar_bindings.valueIterator();
        while (bindings.next()) |mode| {
            if (!mode.isGrowableColumnar()) continue;
            out.builder.has_growable_construction = true;
            break;
        }
    }
    var has_qualified_collection_fields = false;
    for (typing.fields.items(.layout)) |mode| {
        if (!mode.isGrowableColumnar()) continue;
        has_qualified_collection_fields = true;
        out.builder.has_growable_construction = true;
        break;
    }
    if (purpose != .program) for (cases) |case| try out.case_roots.put(gpa, case.decl, {});
    var request_names: TypeRequestOwnerNames = .{ .program = program, .resolution = resolution };
    defer request_names.deinit(gpa);
    out.builder.request_owner_names = &request_names;
    errdefer out.builder.request_owner_names = null;
    out.builder.implementation_rows = typing.implementations;
    out.builder.extern_symbols = &typing.extern_symbols;
    out.builder.zeroed_allocator = @import("intrinsics.zig").libraryExternDecl(program, &program.ast, typing, "linea_alloc");

    switch (purpose) {
        .program => if (resolution.entry != DeclId.none) {
            _ = try internRoot(&out, program, resolution.entry, &.{});
        } else {
            const publishes = program.kind == .library;
            // A named module without an entry is checked for its own bodies.
            // Calls from those bodies discover any instantiations in imports.
            const primary_only = publishes or program.source.named_module;
            for (program.modules, 0..) |_, module_index| {
                if (primary_only and ModuleId.from(module_index) != program.source.primary) continue;
                for (program.declsOf(ModuleId.from(module_index))) |d| {
                    if (publishes and !program.ast.declIsExport(d)) continue;
                    if (program.ast.declTag(d) != .function) continue;
                    if (program.ast.declTypeParams(d).len > 0) continue;
                    if (isFamilyMember(&program.ast, resolution, typing, d)) continue;
                    if (program.ast.declBody(d) == ExprId.none) continue;
                    _ = try internRoot(&out, program, d, &.{});
                }
            }
        },
        .tests, .benchmarks => try seedDispatcher(&out, program, typing, cases),
    }

    var at: u32 = 0;
    while (at < out.builder.table().count()) : (at += 1) {
        try discoverReporting(
            gpa,
            &program.ast,
            program,
            resolution,
            typing,
            &out.pool,
            &out.builder,
            .at(at),
            disposals,
            sink,
        );

        // The runtime unwraps a Result-returning entry and reports its failure.
        // That generated call is emitted after the source body, so it is
        // discovered here, after the body's sites and before the next work item.
        const instance = out.builder.instances.items[at];
        if (instance.key.body == .declaration and instance.key.body.declaration == resolution.entry) {
            const decl = instance.key.body.declaration;
            const origin: types_mod.Instantiation = .{
                .decl = decl,
                .args = instance.key.args,
            };
            const answer = try origin.through(&out.pool, typing.declReturn(decl));
            const view = out.pool.view();
            if (view.failureVariantOf(answer)) |bad| {
                if (view.variantFieldCount(answer, bad) > 0) {
                    const held = view.variantFieldType(answer, bad, 0);
                    if (held != .never) {
                        const report = EntryReporters.init(program).select(try out.pool.capabilityOf(held));
                        if (report != DeclId.none) _ = try internRoot(&out, program, report, &.{held});
                    }
                }
            }
        }
    }

    if (typing.columnar_bindings.count() != 0 or typing.columnar_fields.len != 0 or
        out.builder.reaches_physical_result or out.builder.has_growable_construction)
        try settleArrayResults(gpa, program, resolution, typing, disposals, sink, &out);
    if (!sink.hasErrors())
        try settleRepresentationRequests(gpa, program, resolution, typing, disposals, sink, &out, receipt_allocator);

    // Type sizes require the complete pool. Missing implementations were
    // reported at their call sites during instance discovery.
    try reportOversizedTypes(sink, program, &out.pool, @intCast(typing.pool.len), &typing.written_arrays);
    if (typing.columnar_fields.len != 0 or has_qualified_collection_fields) try prepareQualifiedFields(sink, program, typing, &out.pool);

    out.builder.request_owner_names = null;
    try out.pool.seal();
    return out;
}

/// Fields keep their written layout through substitution. Validate the concrete
/// row and intern the column types before any physical storage is lowered.
fn prepareQualifiedFields(sink: *Sink, program: *const ExpandedProgram, typing: *const Typing, pool: *Typing.Builder) !void {
    var arena = std.heap.ArenaAllocator.init(pool.gpa);
    defer arena.deinit();
    const scratch = arena.allocator();
    var prepared: std.AutoHashMapUnmanaged(types_mod.StorageType, bool) = .empty;
    var qualified: std.AutoHashMapUnmanaged(DeclId, []const u32) = .empty;
    const ast = &program.ast;
    const count = pool.view().pool.len;
    for (0..count) |index| {
        const owner: TypeId = @enumFromInt(@as(u32, @intCast(index)));
        if (pool.get(owner) != .struct_) continue;
        const decl = pool.declOfType(owner) orelse continue;
        if (ast.declTag(decl) != .struct_) continue;
        const fields = ast.declFields(decl);
        const entry = try qualified.getOrPut(scratch, decl);
        if (!entry.found_existing) {
            const declared = pool.typeOfDecl(decl) orelse unreachable;
            var ordinals: std.ArrayList(u32) = .empty;
            for (0..fields.len) |ordinal| {
                if (pool.view().fieldStorage(declared, @intCast(ordinal)).array != .ordinary)
                    try ordinals.append(scratch, @intCast(ordinal));
            }
            entry.value_ptr.* = ordinals.items;
        }
        if (entry.value_ptr.*.len == 0) continue;

        // Unrelated nominal instances may be kept for a type-level fact.
        // Only owners with qualified fields need their concrete parts here.
        try pool.ensureFilled(owner);
        for (entry.value_ptr.*) |ordinal| {
            const field = pool.view().fieldStorage(owner, ordinal);
            if (field.ty == .poison or !try pool.allGround(&.{field.ty})) continue;
            const result = try prepared.getOrPut(scratch, field);
            if (!result.found_existing) result.value_ptr.* = try prepareQualifiedStorage(pool, typing, field.ty, field.array);
            if (!result.value_ptr.*) {
                const at = fields[ordinal].name;
                try sink.addError(.t_soa_layout, ast.fileOf(at), ast.tokenSpan(at), "this qualified field requires owned, copyable records with a representable column layout", if (field.array == .columnar) "instantiate the field with a fixed array of owned, copyable records" else "instantiate the field with a collection of owned, copyable records");
            }
        }
    }
}

fn bindingArrayStorage(typing: *const Typing, resolution: *const Resolution, key: InstanceKey, binding: BindingId) ?types_mod.ArrayStorage {
    if (binding == .none) return null;
    if (typing.columnar_bindings.get(binding)) |storage| return storage;
    switch (resolution.kindOf(binding)) {
        .constant, .capture => return .ordinary,
        .parameter => {
            const owns = switch (resolution.parameterOwner(binding)) {
                .declaration => |decl| key.body == .declaration and key.body.declaration == decl,
                .closure => |closure| key.body == .closure and key.body.closure == closure,
            };
            if (owns) return key.parameterStorage(resolution.paramIndexOf(binding));
        },
        else => {},
    }
    return null;
}

/// Physical result layout is a union of reachable layout origins.
/// Edges connect checked values and already selected calls. A fixed number
/// of modes can enter each node, so propagation does not rewalk source or call bodies.
/// A record array or a reference to it can transport a columnar layout.
/// Nested arrays can carry complete columnar elements.
pub fn columnarRowType(types: Typing, ty: TypeId) ?TypeId {
    var referent = types.observedReceiver(ty).receiver;
    if (types.get(referent) != .array) return null;
    while (types.get(referent) == .array) referent = types.get(referent).array.element;
    return if (types.get(referent) == .struct_) referent else null;
}

fn qualifiedResultStorage(ast: *const Ast, resolution: *const Resolution, typing: *const Typing, key: InstanceKey) ?types_mod.ArrayStorage {
    if (key.body != .declaration or !typecheck.qualifiedResult(ast, resolution, key.body.declaration)) return null;
    return typecheck.writtenColumnarStorage(typing.raw_accesses, typing.*, typing.declReturn(key.body.declaration));
}

fn prepareQualifiedStorage(pool: *Typing.Builder, typing: *const Typing, ty: TypeId, required: types_mod.ArrayStorage) !bool {
    if (required == .columnar) return pool.prepareColumnarArray(ty);
    const types = pool.view();
    const receiver = types.observedReceiver(ty).receiver;
    const represented = if (types.columnarSumPayload(receiver)) |payload| payload.ty else receiver;
    const collection = typing.raw_accesses.collectionOf(&types, represented) orelse return false;
    const row = collection.row;
    return pool.get(row) == .struct_ and pool.get(row).struct_.ownership_policy == .copyable and
        try pool.mayCopy(row) and !try pool.mayCarryDependencies(row) and pool.view().columnarRowFitsBuffer(row) and
        pool.view().storageLayout(.{ .ty = ty, .array = required }) != null;
}

fn qualifiedSignatureHelp(required: types_mod.ArrayStorage) []const u8 {
    return if (required == .columnar) "use a fixed array of owned, copyable records" else "use a collection of owned, copyable records";
}

fn columnarCollectionCandidate(types: Typing, ty: TypeId) bool {
    const receiver = types.observedReceiver(ty).receiver;
    const held = if (types.columnarSumPayload(receiver)) |payload| payload.ty else receiver;
    const collection = types.collectionOf(held) orelse return false;
    return types.get(collection.row) == .struct_;
}

test "columnar representation facts preserve distinct growable modes" {
    const owned = @intFromEnum(ArrayResultFlow.Mode.forStorage(.columnar_vec));
    const borrowed = @intFromEnum(ArrayResultFlow.Mode.forStorage(.columnar_range));
    const unknown = @intFromEnum(ArrayResultFlow.Mode.unresolved);
    const owned_fact: ArrayResultFlow.Node = .{ .modes = owned, .ready = true };
    const borrowed_fact: ArrayResultFlow.Node = .{ .modes = borrowed, .ready = true };
    const mixed: ArrayResultFlow.Node = .{ .modes = owned | borrowed, .ready = true };
    const unsettled: ArrayResultFlow.Node = .{ .modes = owned };
    const partial: ArrayResultFlow.Node = .{ .modes = owned | unknown, .ready = true };
    try std.testing.expectEqual(types_mod.ArrayStorage.columnar_vec, owned_fact.storage().?);
    try std.testing.expectEqual(types_mod.ArrayStorage.columnar_range, borrowed_fact.storage().?);
    try std.testing.expectEqual(@as(?types_mod.ArrayStorage, null), mixed.storage());
    try std.testing.expectEqual(@as(?types_mod.ArrayStorage, null), unsettled.storage());
    try std.testing.expectEqual(@as(?types_mod.ArrayStorage, null), partial.storage());
}

const ArrayResultFlow = struct {
    const Fact = enum(u32) {
        _,

        fn index(self: Fact) usize {
            return @intFromEnum(self);
        }
    };
    const Mode = enum(u5) {
        ordinary = 1,
        columnar = 2,
        columnar_range = 4,
        columnar_vec = 8,
        unresolved = 16,

        fn forStorage(layout: types_mod.ArrayStorage) Mode {
            return switch (layout) {
                .ordinary => .ordinary,
                .columnar => .columnar,
                .columnar_range => .columnar_range,
                .columnar_vec => .columnar_vec,
            };
        }
    };
    const Value = InstanceExpression;
    const Binding = struct { instance: InstanceId, binding: BindingId };
    const Node = struct {
        modes: u5 = 0,
        remaining: usize = 0,
        built: bool = false,
        ready: bool = false,
        waiting_for_call: bool = false,
        users: std.ArrayList(Fact) = .empty,
        calls: std.ArrayList(usize) = .empty,

        fn storage(self: Node) ?types_mod.ArrayStorage {
            if (!self.ready) return null;
            return switch (self.modes) {
                @intFromEnum(Mode.ordinary) => .ordinary,
                @intFromEnum(Mode.columnar) => .columnar,
                @intFromEnum(Mode.columnar_range) => .columnar_range,
                @intFromEnum(Mode.columnar_vec) => .columnar_vec,
                else => null,
            };
        }
    };
    const Argument = struct { ordinal: u32, expression: ExprId, fact: Fact, required: ?types_mod.ArrayStorage };
    const StorageUse = struct { instance: InstanceId, use: ArrayStorageUse, array: Fact };
    const QualifiedBinding = struct { source: Value, array: Fact, required: Mode };
    const Assignment = struct { source: Value, from: Fact, to: Fact };
    const SumReturn = struct {
        ordinary_variant: u32,
        ordinary_is_failure: bool,
        written_layout: ?types_mod.ArrayStorage,
    };
    const Call = struct {
        site: Value,
        protocol: ?ProtocolRole,
        arguments: []const Argument,
        remaining: usize = 0,
        selected: bool = false,
        refused: bool = false,
        layout_mismatch: ?Argument = null,
        collection_refusal: enum { none, row_observation, split_abi, contiguous_rows } = .none,
        split_has_indirect_callback: bool = false,
    };

    scratch: std.mem.Allocator,
    ast: *const Ast,
    typing: *const Typing,
    resolution: *const Resolution,
    table: *TableBuilder,
    nodes: std.ArrayList(Node) = .empty,
    values: std.AutoHashMapUnmanaged(Value, Fact) = .empty,
    initializers: std.AutoHashMapUnmanaged(Binding, Fact) = .empty,
    pending: std.ArrayList(Value) = .empty,
    returned_alternatives: std.AutoHashMapUnmanaged(Value, Mode) = .empty,
    processed_values: usize = 0,
    results: std.ArrayList(?Fact) = .empty,
    ready: std.ArrayList(Fact) = .empty,
    settled: usize = 0,
    calls: std.ArrayList(Call) = .empty,
    by_call: std.AutoHashMapUnmanaged(Value, usize) = .empty,
    ready_calls: std.ArrayList(usize) = .empty,
    storage_uses: std.ArrayList(StorageUse) = .empty,
    qualified_bindings: std.ArrayList(QualifiedBinding) = .empty,
    assignments: std.ArrayList(Assignment) = .empty,

    fn add(self: *ArrayResultFlow) !Fact {
        const id: Fact = @enumFromInt(std.math.cast(u32, self.nodes.items.len) orelse return error.OutOfMemory);
        try self.nodes.append(self.scratch, .{});
        return id;
    }

    fn value(self: *ArrayResultFlow, instance: InstanceId, expr: ExprId) !Fact {
        const key: Value = .{ .instance = instance, .expr = self.ast.withoutGroups(expr) };
        const entry = try self.values.getOrPut(self.scratch, key);
        if (!entry.found_existing) {
            entry.value_ptr.* = try self.add();
            try self.pending.append(self.scratch, key);
        }
        return entry.value_ptr.*;
    }

    fn connect(self: *ArrayResultFlow, from: Fact, to: Fact) !void {
        if (from == to) return;
        const source = &self.nodes.items[from.index()];
        const target = &self.nodes.items[to.index()];
        std.debug.assert(!target.ready);
        if (source.ready) {
            target.modes |= source.modes;
        } else {
            try source.users.append(self.scratch, to);
            target.remaining += 1;
        }
    }

    fn enqueue(self: *ArrayResultFlow, fact: Fact) !void {
        const entry = &self.nodes.items[fact.index()];
        if (!entry.built or entry.ready or entry.waiting_for_call or entry.remaining != 0) return;
        entry.ready = true;
        self.settled += 1;
        if (entry.modes == 0) entry.modes = @intFromEnum(Mode.unresolved);
        try self.ready.append(self.scratch, fact);
    }

    fn seed(self: *ArrayResultFlow, fact: Fact, mode: Mode) void {
        self.nodes.items[fact.index()].modes |= @intFromEnum(mode);
    }

    fn connectValue(self: *ArrayResultFlow, instance: InstanceId, source: ExprId, target: Fact) !void {
        if (source == .none) return;
        try self.connect(try self.value(instance, source), target);
    }

    fn modeOfBinding(self: *const ArrayResultFlow, instance: InstanceId, binding: BindingId) ?Mode {
        const key = self.table.instances.items[instance.index()].key;
        return Mode.forStorage(bindingArrayStorage(self.typing, self.resolution, key, binding) orelse return null);
    }

    /// An inhabited failure contributes the storage of its payload. An
    /// ordinary error stays ordinary even when its carrier has a columnar Ok.
    fn recordPropagatedFailure(self: *ArrayResultFlow, types: Typing, carrier: TypeId, site: Value, operand: ExprId, result: Fact) !bool {
        const failure = types.failureVariantOf(carrier) orelse return false;
        if (types.variantFieldCount(carrier, failure) != 0 and types.variantFieldType(carrier, failure, 0) == .never)
            return false;

        const payload = types.columnarSumPayload(carrier);
        if (self.typing.try_conversions.contains(site.expr)) {
            // A conversion owns its result layout independently of the input.
            self.seed(result, .unresolved);
        } else if (payload != null and payload.?.variant == failure and columnarCollectionCandidate(types, carrier)) {
            try self.connectValue(site.instance, operand, result);
        } else self.seed(result, .ordinary);
        return true;
    }

    /// The non-columnar alternative contains no column descriptor of its own.
    /// A fresh alternative in a returning expression uses the written result
    /// ABI. Values read from existing storage keep their established layout.
    fn recordReturnedAlternatives(self: *ArrayResultFlow, instance: InstanceId, root: ExprId, sum: SumReturn) !void {
        const layout = sum.written_layout orelse return;
        var pending: std.ArrayList(ExprId) = .empty;
        defer pending.deinit(self.table.gpa);
        try pending.append(self.table.gpa, root);
        while (pending.pop()) |source| {
            if (source == .none) continue;
            const expression = self.ast.withoutGroups(source);
            switch (self.ast.exprTag(expression)) {
                .block => try pending.append(self.table.gpa, self.ast.blockOf(expression).tail),
                .marked => try pending.append(self.table.gpa, self.ast.unaryOperand(expression)),
                .conditional => {
                    const conditional = self.ast.conditional(expression);
                    try pending.append(self.table.gpa, conditional.then);
                    try pending.append(self.table.gpa, conditional.otherwise);
                },
                .match_, .match_read => {
                    const arms = self.ast.call(expression).args;
                    var arm: usize = 1;
                    while (arm < arms.len) : (arm += 2) try pending.append(self.table.gpa, arms[arm]);
                },
                else => {
                    if (typecheck.constructedVariant(self.ast, self.resolution, self.typing, expression) == sum.ordinary_variant)
                        try self.returned_alternatives.put(self.scratch, .{ .instance = instance, .expr = expression }, Mode.forStorage(layout));
                },
            }
        }
    }

    fn recordBody(
        self: *ArrayResultFlow,
        flow: *const @import("../ownership/cfg.zig").ValueFlow,
        body: @import("../ownership/cfg.zig").ValueFlow.Body,
        instance: InstanceId,
        result: ?Fact,
        sum_return: ?SumReturn,
        pool: *Typing.Builder,
        scope: types_mod.Instantiation,
    ) !void {
        const operations = flow.operations.slice();
        var returns_value = false;
        for (body.blocks.start..body.blocks.end) |ordinal| {
            if (flow.dominators[ordinal] == .none) continue;
            const block = flow.blocks[ordinal];
            for (flow.values[block.values.start..block.values.end]) |event| {
                if (event.source == .none) continue;
                const ty = self.typing.exprType(event.expression);
                switch (self.ast.exprTag(event.expression)) {
                    .for_, .for_read, .for_inout => {
                        // A value carried out of a walk becomes an ordinary
                        // Option payload. A break from a plain loop instead
                        // transfers the array itself and keeps its layout.
                        const carried = try scope.through(pool, self.typing.exprType(event.source));
                        const row = columnarRowType(pool.view(), carried) orelse continue;
                        if (pool.get(row).struct_.ownership_policy != .copyable) continue;
                        try self.storage_uses.append(self.scratch, .{
                            .instance = instance,
                            .use = .{ .at = event.source, .array = event.source, .kind = .variant_payload },
                            .array = try self.value(instance, event.source),
                        });
                        continue;
                    },
                    else => {},
                }
                switch (self.typing.get(ty)) {
                    .array, .borrow, .parameter => {},
                    .struct_, .enum_ => if (!self.table.has_growable_construction) continue,
                    else => continue,
                }
                if (!self.canCarryColumnar(pool, try scope.through(pool, ty))) continue;
                try self.connectValue(instance, event.source, try self.value(instance, event.expression));
            }
            for (block.operations.start..block.operations.end) |index| {
                const source = operations.items(.source)[index];
                const tag = operations.items(.tag)[index];
                // A call holds each borrowed argument (including the
                // selected branch of a conditional operand) until it runs.
                // A lending pattern records the place it observes as source.
                if (tag == .held or tag == .lent) {
                    const row = if (tag == .held) operations.items(.expression)[index] else source;
                    if (try columnarRowBase(self.ast, self.typing, pool, scope, row, self.table.has_growable_construction)) |base| {
                        try self.storage_uses.append(self.scratch, .{
                            .instance = instance,
                            .use = .{ .at = row, .array = base, .kind = .row_observation },
                            .array = try self.value(instance, base),
                        });
                    }
                }
                if (source == .none) continue;
                switch (tag) {
                    .returned => if (result) |destination| {
                        if (sum_return) |sum| {
                            const exit = operations.items(.expression)[index];
                            // A newly formed ordinary alternative uses the
                            // result layout selected by its columnar payload.
                            if (self.ast.exprTag(exit) == .try_) {
                                if (!sum.ordinary_is_failure) {
                                    const carrier = try scope.through(pool, self.typing.exprType(source));
                                    if (try self.recordPropagatedFailure(pool.view(), carrier, .{ .instance = instance, .expr = exit }, source, destination))
                                        returns_value = true;
                                }
                                continue;
                            }
                            if (operations.items(.projection)[index] == .whole)
                                try self.recordReturnedAlternatives(instance, source, sum);
                            if (typecheck.constructedVariant(self.ast, self.resolution, self.typing, source) == sum.ordinary_variant) continue;
                        }
                        if (try scope.through(pool, self.typing.exprType(source)) == .never) continue;
                        returns_value = true;
                        if (operations.items(.projection)[index] == .whole) {
                            try self.connectValue(instance, source, destination);
                        } else {
                            self.seed(destination, .unresolved);
                        }
                    },
                    .init, .lent => {
                        if (tag == .init and operations.items(.replaces)[index]) {
                            const target = operations.items(.expression)[index];
                            const target_type = self.typing.exprType(target);
                            if (!self.canCarryColumnar(pool, try scope.through(pool, target_type))) continue;
                            try self.assignments.append(self.scratch, .{
                                .source = .{ .instance = instance, .expr = self.ast.withoutGroups(source) },
                                .from = try self.value(instance, source),
                                .to = try self.value(instance, target),
                            });
                            continue;
                        }
                        const projection = operations.items(.projection)[index];
                        const step = if (projection == .part)
                            (flow.pattern_parts.get(projection.part) orelse continue).step
                        else
                            projection;
                        const binding = operations.items(.place)[index].root;
                        if (binding == .none) continue;
                        const ty = self.typing.bindingType(binding);
                        switch (self.typing.get(ty)) {
                            .array, .borrow, .parameter => {},
                            .struct_, .enum_ => if (!self.table.has_growable_construction) continue,
                            else => continue,
                        }
                        const concrete = try scope.through(pool, ty);
                        if (!self.canCarryColumnar(pool, concrete)) continue;
                        const declared = self.modeOfBinding(instance, binding);
                        const fixed = switch (step) {
                            .field, .element_component => true,
                            .payload => |payload| fixed: {
                                if (!self.table.has_growable_construction or payload.index != 0) break :fixed true;
                                const carrier = try scope.through(pool, self.typing.exprType(source));
                                const types = pool.view();
                                const sum = types.observedReceiver(carrier).receiver;
                                const selected = types.columnarSumPayload(sum) orelse break :fixed true;
                                const bound = types.observedReceiver(concrete).receiver;
                                break :fixed payload.variant != selected.variant or selected.ty != bound or
                                    !columnarCollectionCandidate(types, sum);
                            },
                            .whole => if (projection == .part)
                                (self.typing.partSelection(projection.part) orelse continue) == .base
                            else newtype: {
                                const carrier = try scope.through(pool, self.typing.exprType(source));
                                const receiver = pool.view().observedReceiver(carrier).receiver;
                                break :newtype pool.get(receiver) == .newtype;
                            },
                            else => false,
                        };
                        // Declared parts have fixed storage except a canonical
                        // success payload, whose mode is carried by the sum.
                        const input = if (fixed) value: {
                            const fact = try self.add();
                            self.seed(fact, declared orelse .ordinary);
                            break :value fact;
                        } else switch (step) {
                            .whole => if (projection == .whole) try self.value(instance, source) else continue,
                            .payload => try self.value(instance, source),
                            .element, .index => element: {
                                const carrier = try scope.through(pool, self.typing.exprType(source));
                                const types = pool.view();
                                const array = types.observedReceiver(carrier).receiver;
                                const row = types.observedReceiver(concrete).receiver;
                                // A lending fixed-array walk observes the same
                                // physical element as a consuming walk. Match
                                // the checked row, ignoring its borrow wrapper.
                                if (types.get(array) != .array) continue;
                                const element_type = types.get(array).array.element;
                                if (element_type != concrete and element_type != row) continue;
                                break :element try self.value(instance, source);
                            },
                            else => continue,
                        };
                        if (declared) |mode| {
                            if (mode != .ordinary) try self.qualified_bindings.append(self.scratch, .{
                                .source = .{ .instance = instance, .expr = self.ast.withoutGroups(source) },
                                .array = input,
                                .required = mode,
                            });
                        } else {
                            try self.initializers.put(self.scratch, .{ .instance = instance, .binding = binding }, input);
                        }
                    },
                    else => {},
                }
            }
        }
        if (result) |destination| if (!returns_value) {
            // A body with no value-producing exit still has a callable ABI.
            // Use its declared layout, with the ordinary ABI as the default.
            const key = self.table.instances.items[instance.index()].key;
            const required = qualifiedResultStorage(self.ast, self.resolution, self.typing, key) orelse .ordinary;
            self.seed(destination, Mode.forStorage(required));
        };
    }

    fn isGrowableSuccessCarrier(self: *ArrayResultFlow, pool: *Typing.Builder, instance: InstanceId, operand: ExprId) !bool {
        if (!self.table.has_growable_construction) return false;
        const written = self.typing.exprType(operand);
        if (self.typing.columnarSumSuccess(written) == null) return false;
        const key = self.table.instances.items[instance.index()].key;
        const source = sourceBody(self.ast, self.resolution, self.typing, key) orelse return false;
        const parameters = typecheck.bodyParametersOf(self.ast, self.resolution, self.typing, source.decl);
        const scope = try parameters.instantiation(self.table.gpa, key.body, source.decl, key.args, key.self_ty, key.impl_args);
        defer self.table.gpa.free(scope.args);
        const carrier = try scope.through(pool, written);
        const types = pool.view();
        const payload = types.columnarSumPayload(carrier) orelse return false;
        return types.successVariantOf(carrier) == payload.variant and columnarCollectionCandidate(types, carrier);
    }

    fn finishSources(self: *ArrayResultFlow, pool: *Typing.Builder) !void {
        while (self.processed_values < self.pending.items.len) : (self.processed_values += 1) {
            const item = self.pending.items[self.processed_values];
            const fact = self.values.get(item).?;
            if (self.returned_alternatives.get(item)) |mode| {
                self.seed(fact, mode);
                continue;
            }
            if (self.typing.constantValue(self.resolution.targetOf(item.expr)) != null) {
                self.seed(fact, .ordinary);
                continue;
            }
            switch (self.ast.exprTag(item.expr)) {
                .name_ref, .param_argument => {
                    const binding = self.resolution.targetOf(item.expr);
                    if (self.modeOfBinding(item.instance, binding)) |mode| {
                        self.seed(fact, mode);
                    } else if (self.initializers.get(.{ .instance = item.instance, .binding = binding })) |source| {
                        try self.connect(source, fact);
                    } else {
                        self.seed(fact, .unresolved);
                    }
                },
                .array_literal => self.seed(fact, Mode.forStorage(self.typing.columnar_constructions.get(item.expr) orelse .ordinary)),
                // A fresh payload-free alternative has the ordinary layout
                // unless its qualified return seeded a mode above.
                .struct_literal, .variant_ref => self.seed(fact, .ordinary),
                .try_, .unwrap_else => {
                    const operand = if (self.ast.exprTag(item.expr) == .try_)
                        self.ast.unaryOperand(item.expr)
                    else
                        self.ast.unwrapElse(item.expr).operand;
                    // For `else`, the ownership graph supplies the fallback edge.
                    if (try self.isGrowableSuccessCarrier(pool, item.instance, operand))
                        try self.connectValue(item.instance, operand, fact)
                    else
                        self.seed(fact, .ordinary);
                },
                .field => {
                    const projection = self.typing.placeProjection(item.expr) orelse {
                        // A type-qualified variant is a fresh value, rather
                        // than storage projected through a field.
                        const variant = typecheck.constructedVariant(self.ast, self.resolution, self.typing, item.expr);
                        self.seed(fact, if (variant != null) .ordinary else .unresolved);
                        continue;
                    };
                    if (projection.isGrowableColumn(self.typing)) {
                        self.seed(fact, .ordinary);
                        continue;
                    }
                    const member = projection.field orelse {
                        self.seed(fact, .unresolved);
                        continue;
                    };
                    const receiver = if (projection.column) self.typing.get(projection.receiver).array.element else projection.receiver;
                    const storage = self.typing.fieldStorage(receiver, member.index()).array;
                    self.seed(fact, Mode.forStorage(storage));
                },
                .index => {
                    const base = self.ast.binary(item.expr).lhs;
                    const receiver = self.typing.observedReceiver(self.typing.exprType(base)).receiver;
                    const shape = self.typing.get(receiver);
                    if (self.typing.call_index.rangePlaceOf(self.typing, item.expr) != null) {
                        self.seed(fact, .ordinary);
                    } else if (shape == .array and shape.array.element == self.typing.exprType(item.expr) and
                        self.typing.call_index.projectionOf(self.typing, item.expr) == null)
                    {
                        try self.connectValue(item.instance, base, fact);
                    } else self.seed(fact, .unresolved);
                },
                .borrow, .dereference, .copy_, .marked => try self.connectValue(item.instance, self.ast.unaryOperand(item.expr), fact),
                .block, .conditional, .match_, .match_read, .loop_ => {}, // Edges come from ownership's value events.
                .call => {
                    if (self.typing.columnar_constructions.get(item.expr)) |storage| {
                        if (storage.isGrowableColumnar()) {
                            self.seed(fact, Mode.forStorage(storage));
                            continue;
                        }
                    }
                    if (self.table.has_growable_construction) {
                        if (self.typing.columnarSumPayload(self.typing.exprType(item.expr))) |selected| {
                            const call = self.ast.call(item.expr);
                            if (typecheck.constructedVariant(self.ast, self.resolution, self.typing, item.expr)) |variant| {
                                if (variant == selected.variant and call.args.len == 1)
                                    try self.connectValue(item.instance, call.args[0], fact)
                                else
                                    self.seed(fact, .ordinary);
                                continue;
                            }
                        }
                    }
                    if (self.typing.call_index.callOf(self.typing, item.expr)) |call| {
                        if (call.target == .declared) {
                            const raw = self.typing.raw_accesses;
                            const declaration = call.target.declared;
                            // A checked raw slot carries only the ordinary
                            // element representation of its contiguous storage.
                            const result_mode: ?types_mod.ArrayStorage = if (declaration == raw.array_filled or
                                declaration == raw.take or declaration == raw.place)
                                .ordinary
                            else
                                raw.relayout(declaration);
                            if (result_mode) |mode| {
                                self.seed(fact, Mode.forStorage(mode));
                                continue;
                            }
                        }
                    }
                    if (self.by_call.get(item)) |site| {
                        if (!self.calls.items[site].selected) {
                            self.nodes.items[fact.index()].waiting_for_call = true;
                            continue;
                        }
                        if (self.calls.items[site].refused) {
                            self.seed(fact, .unresolved);
                            continue;
                        }
                    }
                    try self.followCall(item, fact);
                },
                else => self.seed(fact, .unresolved),
            }
        }
    }

    fn followCall(self: *ArrayResultFlow, site: Value, destination: Fact) !void {
        const targets = self.table.representation_facts.get(site.instance).?;
        const callee = targets.calls.get(site.expr) orelse {
            const normal = self.typing.call_index.callOf(self.typing, site.expr);
            const mode: Mode = if (normal) |call| switch (call.target) {
                .indirect, .erased => Mode.forStorage(self.typing.get(call.signature).callable.result_storage),
                .array_view => .ordinary,
                .generic_callable => if (self.table.fixed_generic_calls.contains(site))
                    Mode.forStorage(self.typing.get(call.signature).callable.result_storage)
                else
                    .unresolved,
                else => .unresolved,
            } else .unresolved;
            self.seed(destination, mode);
            return;
        };
        if (self.results.items[callee.index()]) |result| {
            try self.connect(result, destination);
        } else {
            const target = self.table.instances.items[callee.index()].key.body;
            const external = target == .declaration and self.ast.declIsExtern(target.declaration);
            self.seed(destination, if (external) .ordinary else .unresolved);
        }
    }

    fn recordCalls(self: *ArrayResultFlow, pool: *Typing.Builder, instance: InstanceId, scope: types_mod.Instantiation) !void {
        const Site = struct {
            expression: ExprId,
            role: ?ProtocolRole,
            callee: InstanceId,

            fn less(_: void, a: @This(), b: @This()) bool {
                if (a.expression != b.expression) return a.expression.index() < b.expression.index();
                return rank(a.role) < rank(b.role);
            }

            fn rank(role: ?ProtocolRole) usize {
                return if (role) |kind| @as(usize, @intFromEnum(kind)) + 1 else 0;
            }
        };
        const targets = self.table.representation_facts.get(instance).?;
        const gpa = self.table.gpa;
        var sites: std.ArrayList(Site) = .empty;
        defer sites.deinit(gpa);
        try sites.ensureTotalCapacity(gpa, @as(usize, targets.calls.count()) + targets.protocol_calls.count());
        var calls = targets.calls.iterator();
        while (calls.next()) |entry| {
            sites.appendAssumeCapacity(.{ .expression = entry.key_ptr.*, .role = null, .callee = entry.value_ptr.* });
        }
        var protocols = targets.protocol_calls.iterator();
        while (protocols.next()) |entry| {
            const protocol = entry.key_ptr.*;
            switch (protocol.role) {
                .iterate, .next => continue,
                .equals, .less => {},
            }
            if (protocol.placement != null) continue;
            sites.appendAssumeCapacity(.{ .expression = protocol.expression, .role = protocol.role, .callee = entry.value_ptr.callee });
        }
        // Call registration feeds the ready queue that creates new instances.
        // Preserve source order within the body when checked-library prefixes
        // shift expression IDs and change their hash-table iteration order.
        std.mem.sort(Site, sites.items, {}, Site.less);
        for (sites.items) |site| {
            const source: Value = .{ .instance = instance, .expr = site.expression };
            if (site.role) |role| {
                const pair = self.ast.binary(site.expression);
                const args = role.comparisonArguments(self.ast.exprTag(site.expression), pair.lhs, pair.rhs);
                try self.recordCall(pool, scope, source, role, site.callee, &args);
            } else {
                const normal = self.typing.call_index.callOf(self.typing, site.expression) orelse continue;
                try self.recordCall(pool, scope, source, null, site.callee, normal.args);
            }
        }
    }

    fn recordCall(self: *ArrayResultFlow, pool: *Typing.Builder, scope: types_mod.Instantiation, site: Value, protocol: ?ProtocolRole, callee: InstanceId, args: []const ExprId) !void {
        const target = self.table.instances.items[callee.index()].key.body;
        if (target != .closure and (target != .declaration or self.ast.declIsExtern(target.declaration) or self.ast.declIsExport(target.declaration))) return;
        const caller = self.table.instances.items[site.instance.index()].key;
        const columnar_split = target == .closure and caller.body == .declaration and
            self.typing.raw_accesses.columnarSplitSource(caller.body.declaration) == caller.parameterStorage(0);
        var arguments: std.ArrayList(Argument) = .empty;
        for (args, 0..) |arg, ordinal| {
            if (arg == .none) continue;
            const ty = try scope.through(pool, self.typing.exprType(arg));
            if (!self.canCarryColumnar(pool, ty)) continue;
            const fact = if (columnar_split) split: {
                // The canonical split callback receives the two checked
                // ranges of the same columnar owner.
                const types = pool.view();
                const range = types.collectionOf(types.observedReceiver(ty).receiver) orelse continue;
                if (range.kind != .view) continue;
                const range_fact = try self.add();
                self.seed(range_fact, .columnar_range);
                break :split range_fact;
            } else try self.value(site.instance, arg);
            try arguments.append(self.scratch, .{
                .ordinal = @intCast(ordinal),
                .expression = arg,
                .fact = fact,
                .required = if (target == .declaration and typecheck.qualifiedParameter(self.ast, self.resolution, target.declaration, ordinal))
                    typecheck.writtenColumnarStorage(self.typing.raw_accesses, pool.view(), ty)
                else
                    null,
            });
        }
        if (arguments.items.len == 0) return;
        const index = self.calls.items.len;
        if (protocol == null) try self.by_call.put(self.scratch, site, index);
        var call: Call = .{ .site = site, .protocol = protocol, .arguments = arguments.items };
        if (target == .declaration and self.typing.raw_accesses.columnarSplitSource(target.declaration) != null) {
            const callback = try scope.through(pool, self.typing.exprType(args[2]));
            call.split_has_indirect_callback = pool.get(callback) != .closure;
        }
        for (arguments.items) |argument| {
            const fact = &self.nodes.items[argument.fact.index()];
            if (fact.ready) continue;
            call.remaining += 1;
            try fact.calls.append(self.scratch, index);
        }
        try self.calls.append(self.scratch, call);
        if (call.remaining == 0) try self.ready_calls.append(self.scratch, index);
    }

    fn canCarryColumnar(self: *const ArrayResultFlow, pool: *const Typing.Builder, ty: TypeId) bool {
        const types = pool.view();
        if (columnarRowType(types, ty) != null) return true;
        // Discovery's pool is still open. Track the nominal collection here;
        // only a checked producer can seed the columnar mode, and MIR verifies
        // that its settled row and allocator can use that physical layout.
        return self.table.has_growable_construction and columnarCollectionCandidate(types, ty);
    }

    fn buildNew(self: *ArrayResultFlow, execution: *const @import("../ownership/cfg.zig").ValueFlow, pool: *Typing.Builder) !void {
        const start = self.results.items.len;
        const end = self.table.instances.items.len;
        const first_fact = self.nodes.items.len;
        try self.results.resize(self.scratch, end);
        @memset(self.results.items[start..], null);
        for (start..end) |ordinal| {
            const instance_id: InstanceId = .at(@intCast(ordinal));
            const key = self.table.instances.items[ordinal].key;
            const source = sourceBody(self.ast, self.resolution, self.typing, key) orelse continue;
            if (source.body == .none) continue;
            const parameters = typecheck.bodyParametersOf(self.ast, self.resolution, self.typing, source.decl);
            const scope = try parameters.instantiation(self.table.gpa, key.body, source.decl, key.args, key.self_ty, key.impl_args);
            defer self.table.gpa.free(scope.args);
            const ty = try scope.through(pool, source.returns);
            const result = if (self.canCarryColumnar(pool, ty)) try self.add() else null;
            const types = pool.view();
            const selected = if (self.table.has_growable_construction and result != null) types.columnarSumPayload(ty) else null;
            const sum_return: ?SumReturn = if (selected) |payload| sum: {
                const failure = types.failureVariantOf(ty).?;
                break :sum .{
                    .ordinary_variant = if (payload.variant == failure) types.successVariantOf(ty).? else failure,
                    .ordinary_is_failure = payload.variant != failure,
                    .written_layout = qualifiedResultStorage(self.ast, self.resolution, self.typing, key),
                };
            } else null;
            self.results.items[ordinal] = result;
            const body_key: @import("../ownership/cfg.zig").ValueFlow.BodyKey = switch (key.body) {
                .declaration => |decl| .{ .declaration = decl },
                .closure => |closure| .{ .closure = self.typing.closureOf(closure).expr },
                else => unreachable,
            };
            if (key.body == .declaration) if (result) |fact| {
                const raw = self.typing.raw_accesses;
                const receiver = key.parameterStorage(0);
                const declaration = key.body.declaration;
                const columnar_source: ?types_mod.ArrayStorage = if (raw.columnarVectorSlice(declaration))
                    .columnar_vec
                else if (raw.columnarSliceSubspan(declaration))
                    .columnar_range
                else
                    null;
                if (columnar_source) |expected| {
                    // These two adapters derive their descriptor layout from
                    // the receiver, including the Some payload of subspan.
                    const mode: Mode = if (receiver == expected) .columnar_range else if (receiver == .ordinary) .ordinary else .unresolved;
                    self.seed(fact, mode);
                    continue;
                }
            };
            if (execution.bodyFor(body_key)) |body|
                try self.recordBody(execution, body, instance_id, result, sum_return, pool, scope);
            try self.recordCalls(pool, instance_id, scope);
            if (self.table.array_storage_uses.get(instance_id)) |sites| {
                for (sites.items) |site| {
                    try self.storage_uses.append(self.scratch, .{
                        .instance = instance_id,
                        .use = site,
                        .array = try self.value(instance_id, site.array),
                    });
                }
            }
        }
        try self.finishSources(pool);
        for (first_fact..self.nodes.items.len) |ordinal| {
            self.nodes.items[ordinal].built = true;
            try self.enqueue(@enumFromInt(ordinal));
        }
    }

    /// A recursive return can close without an argument guess. Exclude
    /// every value that still depends on an unselected call before taking
    /// the union of origins in the remaining dependency cycles.
    fn closeRecursiveResults(self: *ArrayResultFlow) !bool {
        if (self.settled == self.nodes.items.len) return false;
        var arena = std.heap.ArenaAllocator.init(self.table.gpa);
        defer arena.deinit();
        const scratch = arena.allocator();
        const blocked = try scratch.alloc(bool, self.nodes.items.len);
        @memset(blocked, false);
        var work: std.ArrayList(Fact) = .empty;
        for (self.nodes.items, 0..) |entry, ordinal| {
            if (!entry.waiting_for_call) continue;
            blocked[ordinal] = true;
            try work.append(scratch, @enumFromInt(ordinal));
        }
        while (work.pop()) |fact| {
            for (self.nodes.items[fact.index()].users.items) |user| {
                if (blocked[user.index()]) continue;
                blocked[user.index()] = true;
                try work.append(scratch, user);
            }
        }
        for (self.nodes.items, blocked, 0..) |entry, is_blocked, ordinal| {
            if (!entry.ready and !is_blocked and entry.modes != 0)
                try work.append(scratch, @enumFromInt(ordinal));
        }
        try self.spreadCycleModes(scratch, blocked, &work);
        for (self.nodes.items, blocked, 0..) |*entry, is_blocked, ordinal| {
            if (entry.ready or is_blocked or entry.modes != 0) continue;
            entry.modes = @intFromEnum(Mode.unresolved);
            try work.append(scratch, @enumFromInt(ordinal));
        }
        try self.spreadCycleModes(scratch, blocked, &work);
        const before = self.settled;
        for (self.nodes.items, blocked, 0..) |*entry, is_blocked, ordinal| {
            if (entry.ready or is_blocked) continue;
            entry.ready = true;
            self.settled += 1;
            try self.ready.append(self.scratch, @enumFromInt(ordinal));
        }
        return self.settled != before;
    }

    fn publishLocalLayouts(self: *ArrayResultFlow, live: []const bool, sink: *Sink, refused: *std.AutoHashMapUnmanaged(ExprId, void)) !void {
        const kept = self.table.array_value_layout_arena.allocator();
        var values_by_instance: std.AutoHashMapUnmanaged(InstanceId, *ArrayExpressionLayouts) = .empty;
        for (self.pending.items) |site| {
            if (!live[site.instance.index()]) continue;
            const fact = self.nodes.items[self.values.get(site).?.index()];
            if (fact.storage()) |storage| {
                const row = try values_by_instance.getOrPut(self.scratch, site.instance);
                if (!row.found_existing) {
                    row.value_ptr.* = try kept.create(ArrayExpressionLayouts);
                    row.value_ptr.*.* = .empty;
                    self.table.instances.items[site.instance.index()].array_value_layouts = row.value_ptr.*;
                }
                try row.value_ptr.*.put(kept, site.expr, storage);
            } else switch (self.ast.exprTag(site.expr)) {
                .conditional, .match_, .match_read, .loop_, .unwrap_else => {
                    if ((try refused.getOrPut(self.scratch, site.expr)).found_existing) continue;
                    const concrete_modes = fact.modes & ~@intFromEnum(Mode.unresolved);
                    const growable = concrete_modes & (@intFromEnum(Mode.columnar_vec) | @intFromEnum(Mode.columnar_range)) != 0;
                    const message = if (@popCount(concrete_modes) > 1)
                        if (growable) "this control-flow join has incompatible collection layouts" else "this control-flow join has incompatible array layouts"
                    else if (growable) "cannot establish a physical collection layout for this control-flow join" else "cannot establish a physical array layout for this control-flow join";
                    try sink.addError(.t_soa_layout, self.ast.fileOfExpr(site.expr), self.ast.exprSpan(site.expr), message, "produce the same layout on every incoming path with explicit relayout where needed");
                },
                else => {},
            }
        }
        for (self.assignments.items) |assignment| {
            if (!live[assignment.source.instance.index()]) continue;
            const from = self.nodes.items[assignment.from.index()].storage();
            const to = self.nodes.items[assignment.to.index()].storage();
            const settled = from != null and to != null;
            if (settled and from == to) continue;
            const expression = assignment.source.expr;
            if ((try refused.getOrPut(self.scratch, expression)).found_existing) continue;
            const message = if (settled)
                "this assignment changes the array's established layout"
            else
                "cannot establish compatible array layouts for this assignment";
            try sink.addError(.t_soa_layout, self.ast.fileOfExpr(expression), self.ast.exprSpan(expression), message, "assign an array with the destination's layout or use an explicit relayout");
        }
        for (self.qualified_bindings.items) |binding| {
            if (!live[binding.source.instance.index()]) continue;
            const fact = self.nodes.items[binding.array.index()];
            if (fact.ready and fact.modes == @intFromEnum(binding.required)) continue;
            const expression = binding.source.expr;
            if ((try refused.getOrPut(self.scratch, expression)).found_existing) continue;
            const message, const help = switch (binding.required) {
                .columnar_range => .{ "this binding requires a columnar row range", "supply a range borrowed from columnar storage" },
                .columnar_vec => .{ "this binding requires a columnar vector", "supply a vector with columnar storage" },
                .columnar => .{ "this binding requires a columnar array", "construct the array in the binding or explicitly use `mem.to_soa`" },
                .ordinary, .unresolved => unreachable,
            };
            try sink.addError(.t_soa_layout, self.ast.fileOfExpr(expression), self.ast.exprSpan(expression), message, help);
        }
    }

    fn spreadCycleModes(self: *ArrayResultFlow, scratch: std.mem.Allocator, blocked: []const bool, work: *std.ArrayList(Fact)) !void {
        while (work.pop()) |fact| {
            const source = self.nodes.items[fact.index()];
            for (source.users.items) |user| {
                const target = &self.nodes.items[user.index()];
                if (target.ready or blocked[user.index()]) continue;
                const combined = target.modes | source.modes;
                if (combined == target.modes) continue;
                target.modes = combined;
                try work.append(scratch, user);
            }
        }
    }

    fn publishReady(self: *ArrayResultFlow) !void {
        while (self.ready.pop()) |fact| {
            const entry = self.nodes.items[fact.index()];
            for (entry.users.items) |id| {
                const user = &self.nodes.items[id.index()];
                user.modes |= entry.modes;
                user.remaining -= 1;
                try self.enqueue(id);
            }
            for (entry.calls.items) |index| {
                const call = &self.calls.items[index];
                call.remaining -= 1;
                if (call.remaining == 0) try self.ready_calls.append(self.scratch, index);
            }
        }
    }
};

/// Follow only published call targets and fixed body references. Both
/// layout diagnostics and final instance compaction use this reachability.
fn collectReachedInstances(
    gpa: std.mem.Allocator,
    builder: *const TableBuilder,
    canonical: ?[]const InstanceId,
    origins: ?*const std.AutoHashMapUnmanaged(InstanceId, InstanceId),
    layout_flow: ?*const ArrayResultFlow,
) ![]InstanceId {
    const Walk = struct {
        gpa: std.mem.Allocator,
        canonical: ?[]const InstanceId,
        seen: []bool,
        reached: std.ArrayList(InstanceId) = .empty,

        fn add(self: *@This(), id: InstanceId) !void {
            const selected = if (self.canonical) |aliases| aliases[id.index()] else id;
            if (self.seen[selected.index()]) return;
            self.seen[selected.index()] = true;
            try self.reached.append(self.gpa, selected);
        }
    };
    const visited = try gpa.alloc(bool, builder.instances.items.len);
    defer gpa.free(visited);
    @memset(visited, false);
    var walk: Walk = .{ .gpa = gpa, .canonical = canonical, .seen = visited };
    errdefer walk.reached.deinit(gpa);
    var roots = builder.roots.keyIterator();
    while (roots.next()) |root| try walk.add(root.*);
    var cursor: usize = 0;
    while (cursor < walk.reached.items.len) : (cursor += 1) {
        const owner = walk.reached.items[cursor];
        const facts = builder.representation_facts.get(owner).?;
        if (facts.erased_callable) |callee| try walk.add(callee);
        var calls = facts.calls.iterator();
        while (calls.next()) |call| {
            // A refused call keeps its provisional target while layout
            // settlement runs. That body is not reached through this site.
            if (layout_flow) |flow| {
                const site: ArrayResultFlow.Value = .{ .instance = owner, .expr = call.key_ptr.* };
                if (flow.by_call.get(site)) |index| {
                    if (flow.calls.items[index].refused) continue;
                }
            }
            try walk.add(call.value_ptr.*);
        }
        var placed_calls = facts.placed_calls.valueIterator();
        while (placed_calls.next()) |callee| try walk.add(callee.*);
        var protocols = facts.protocol_calls.valueIterator();
        while (protocols.next()) |call| try walk.add(call.callee);
        const logical = if (origins) |rows| rows.get(owner) orelse owner else owner;
        const refs = builder.reference_ranges.items[logical.index()];
        for (builder.reference_targets.items[refs.start..refs.end]) |callee| try walk.add(callee);
        if (builder.release_plans.get(owner)) |plan|
            for (plan.calls) |call| try walk.add(call.callee);
    }
    return walk.reached.toOwnedSlice(gpa);
}

fn settleArrayResults(
    gpa: std.mem.Allocator,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    disposals: *const DisposalPlan,
    sink: *Sink,
    out: *Instantiation,
) !void {
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var flow: ArrayResultFlow = .{
        .scratch = arena.allocator(),
        .ast = &program.ast,
        .resolution = resolution,
        .typing = typing,
        .table = &out.builder,
    };
    try flow.buildNew(&disposals.value_flow, &out.pool);
    while (true) {
        try flow.publishReady();
        const index = flow.ready_calls.pop() orelse {
            if (try flow.closeRecursiveResults()) continue;
            break;
        };
        const call = flow.calls.items[index];
        const targets = out.builder.representation_facts.get(call.site.instance).?;
        const callee = if (call.protocol) |role|
            &targets.protocol_calls.getPtr(.{ .expression = call.site.expr, .role = role }).?.callee
        else
            targets.calls.getPtr(call.site.expr).?;
        var key = out.builder.instances.items[callee.index()].key;
        var layouts: std.ArrayList(InstanceKey.ParameterLayout) = .empty;
        for (call.arguments) |argument| {
            const selected = &flow.calls.items[index];
            const storage = flow.nodes.items[argument.fact.index()].storage() orelse {
                selected.refused = true;
                continue;
            };
            if (storage.isGrowableColumnar() and key.body == .declaration) {
                const declaration = key.body.declaration;
                if (typing.raw_accesses.requiresContiguousCollection(declaration, argument.ordinal)) {
                    selected.refused = true;
                    selected.collection_refusal = .contiguous_rows;
                    continue;
                }
                if (argument.ordinal == 0 and typing.raw_accesses.observesCollectionRow(declaration)) {
                    selected.refused = true;
                    selected.collection_refusal = .row_observation;
                    continue;
                }
                if (argument.ordinal == 0 and call.split_has_indirect_callback) {
                    selected.refused = true;
                    selected.collection_refusal = .split_abi;
                    continue;
                }
            }
            if (argument.required != null and storage != argument.required.?) {
                selected.refused = true;
                if (selected.layout_mismatch == null) selected.layout_mismatch = argument;
            } else if (storage != .ordinary) {
                try layouts.append(flow.scratch, .{ .ordinal = argument.ordinal, .storage = storage });
            }
        }
        flow.calls.items[index].selected = true;
        const refused = flow.calls.items[index].refused;
        if (!refused) {
            key.parameter_layouts = layouts.items;
            if (key.body == .declaration and key.parameterStorage(0) == .columnar_vec) {
                if (typing.raw_accesses.columnarVectorMethod(key.body.declaration)) |columnar|
                    key.body = .{ .declaration = columnar };
            }
            const selected = try out.builder.intern(key, program, &out.pool);
            callee.* = selected.id;
            var next = flow.results.items.len;
            while (next < out.builder.instances.items.len) : (next += 1) {
                try discoverReporting(gpa, &program.ast, program, resolution, typing, &out.pool, &out.builder, .at(@intCast(next)), disposals, sink);
            }
            if (next != flow.results.items.len) try flow.buildNew(&disposals.value_flow, &out.pool);
        }
        if (call.protocol == null) if (flow.values.get(call.site)) |fact| {
            flow.nodes.items[fact.index()].waiting_for_call = false;
            if (refused) flow.seed(fact, .unresolved) else try flow.followCall(call.site, fact);
            try flow.enqueue(fact);
        };
    }
    const reached = try collectReachedInstances(flow.scratch, &out.builder, null, null, &flow);
    const live = try flow.scratch.alloc(bool, flow.results.items.len);
    @memset(live, false);
    for (reached) |id| live[id.index()] = true;
    var refused_uses: std.AutoHashMapUnmanaged(ExprId, void) = .empty;
    try flow.publishLocalLayouts(live, sink, &refused_uses);
    for (flow.storage_uses.items) |tracked| {
        if (!live[tracked.instance.index()]) continue;
        const fact = flow.nodes.items[tracked.array.index()];
        if (fact.storage() == tracked.use.required) continue;
        const expression = tracked.use.at;
        if ((try refused_uses.getOrPut(flow.scratch, expression)).found_existing) continue;
        const columnar = fact.modes & @intFromEnum(ArrayResultFlow.Mode.columnar) != 0;
        const growable = fact.modes & (@intFromEnum(ArrayResultFlow.Mode.columnar_vec) | @intFromEnum(ArrayResultFlow.Mode.columnar_range)) != 0;
        const message = switch (tracked.use.kind) {
            .row_slice => if (columnar) typecheck.columnar_row_slice_message else "cannot establish contiguous row storage for this slice",
            .row_observation => if (columnar or growable) typecheck.columnar_row_observation_message else "cannot establish a contiguous address for this row",
            .row_walk => if (growable) "a columnar collection cannot lend whole rows during iteration" else if (columnar) typecheck.columnar_row_walk_message else "cannot establish contiguous rows for this lending walk",
            .callable_abi => if (tracked.use.required != .ordinary) "this argument does not match the callable's columnar storage layout" else if (growable) "a columnar collection cannot cross this callable ABI" else if (columnar) "a columnar array cannot cross this callable ABI" else "cannot establish contiguous array storage for this callable ABI",
            .field => if (growable or tracked.use.required.isGrowableColumnar()) "this field initializer does not match its declared collection layout" else typecheck.array_field_layout_message,
            .element => if (growable) "an array element must match its declared collection layout" else "an array element must match its declared array layout",
            .variant_payload => if (growable) "a columnar collection cannot be stored in an ordinary variant payload" else if (columnar) "a columnar array cannot be stored in an ordinary variant payload" else "cannot establish ordinary array layout for this variant payload",
            .newtype_base => if (growable) "a columnar collection cannot be stored in an ordinary newtype base" else if (columnar) "a columnar array cannot be stored in an ordinary newtype base" else "cannot establish ordinary array layout for this newtype base",
            .capture => if (growable) "a columnar collection cannot be stored in an ordinary closure capture" else if (columnar) "a columnar array cannot be stored in an ordinary closure capture" else "cannot establish ordinary array layout for this closure capture",
        };
        const help = switch (tracked.use.kind) {
            .row_slice => typecheck.columnar_row_slice_help,
            .row_observation => typecheck.columnar_row_observation_help,
            .row_walk => if (growable) "iterate over indices and read fields or explicitly copy each row" else typecheck.columnar_row_walk_help,
            .callable_abi => switch (tracked.use.required) {
                .ordinary => if (growable) "call a known function directly or pass a collection with ordinary storage" else "pass an ordinary array or explicitly convert with `mem.to_aos`",
                .columnar => "pass an array with columnar storage",
                .columnar_range => "pass a range borrowed from a columnar owner",
                .columnar_vec => "pass a vector with columnar storage",
            },
            .field, .element, .variant_payload, .newtype_base, .capture => switch (tracked.use.required) {
                .ordinary => if (growable) "supply a collection with ordinary storage" else "supply an ordinary array or convert with `mem.to_aos`",
                .columnar => "supply a columnar array or convert with `mem.to_soa`",
                .columnar_range => "supply a range borrowed from a columnar owner",
                .columnar_vec => "supply a vector with columnar storage",
            },
        };
        try sink.addError(.t_soa_layout, program.ast.fileOfExpr(expression), program.ast.exprSpan(expression), message, help);
    }
    for (flow.calls.items) |call| {
        if (!live[call.site.instance.index()] or (call.selected and !call.refused)) continue;
        if (call.collection_refusal != .none) {
            const expression = call.site.expr;
            if (!(try refused_uses.getOrPut(flow.scratch, expression)).found_existing) {
                const message, const help = switch (call.collection_refusal) {
                    .row_observation => .{ typecheck.columnar_row_observation_message, typecheck.columnar_row_observation_help },
                    .split_abi => .{ "a columnar split needs a callback with a verified columnar View ABI", "pass a statically resolved closure" },
                    .contiguous_rows => .{ "this operation requires contiguous row storage", "use indexed row copies or supply an ordinary collection" },
                    .none => unreachable,
                };
                try sink.addError(.t_soa_layout, program.ast.fileOfExpr(expression), program.ast.exprSpan(expression), message, help);
            }
            continue;
        }
        if (call.layout_mismatch) |argument| {
            const message, const help = switch (argument.required.?) {
                .columnar => .{ "this parameter requires a columnar array", "pass an array with columnar storage or explicitly use `mem.to_soa`" },
                .columnar_vec => .{ "this parameter requires a columnar vector", "pass a vector with columnar storage" },
                .columnar_range => .{ "this parameter requires a columnar row range", "pass a range borrowed from a columnar owner" },
                .ordinary => unreachable,
            };
            try sink.addError(.t_soa_layout, program.ast.fileOfExpr(argument.expression), program.ast.exprSpan(argument.expression), message, help);
            continue;
        }
        const expression = call.site.expr;
        try sink.addError(
            .t_soa_layout,
            program.ast.fileOfExpr(expression),
            program.ast.exprSpan(expression),
            "cannot establish a physical layout for this call argument",
            "supply an argument with a known array representation",
        );
    }
    for (reached) |id| {
        const instance = &out.builder.instances.items[id.index()];
        const result = flow.results.items[id.index()] orelse continue;
        const fact = flow.nodes.items[result.index()];
        const storage = fact.storage();
        if (qualifiedResultStorage(flow.ast, flow.resolution, typing, instance.key)) |required| {
            if (storage != required) {
                const message, const help = switch (required) {
                    .columnar => .{ "this result requires a columnar array on every returning path", "construct the array in the result or explicitly use `mem.to_soa`" },
                    .columnar_vec => .{ "this result requires a columnar vector on every returning path", "return a vector with columnar storage" },
                    .columnar_range => .{ "this result requires a columnar row range on every returning path", "return a range borrowed from a columnar owner" },
                    .ordinary => unreachable,
                };
                const written = flow.ast.declReturnRef(instance.key.body.declaration).at;
                try sink.addError(.t_soa_layout, flow.ast.fileOf(written), flow.ast.tokenSpan(written), message, help);
                continue;
            }
        }
        if (storage) |layout| {
            instance.array_result = layout;
        } else {
            const source = sourceBody(&program.ast, resolution, typing, instance.key).?;
            try sink.addError(
                .t_soa_layout,
                program.ast.fileOfExpr(source.body),
                program.ast.exprSpan(source.body),
                "cannot establish one physical layout for this array result",
                "all returning paths must produce compatible layouts",
            );
        }
    }

    // Materialized code addresses use the structural callable ABI. Check
    // concrete result facts as well as written qualifiers so an ordinary
    // signature cannot erase a columnar result inferred from its body.
    for (reached) |id| {
        const instance = out.builder.instances.items[id.index()];
        if (instance.key.body == .erased_entry) {
            const range = out.builder.reference_ranges.items[id.index()];
            for (out.builder.reference_targets.items[range.start..range.end]) |closure_id| {
                const target = out.builder.instances.items[closure_id.index()];
                if (target.key.body != .closure or target.array_result == .ordinary) continue;
                const expression = typing.closureOf(target.key.body.closure).expr;
                if ((try refused_uses.getOrPut(flow.scratch, expression)).found_existing) continue;
                try sink.addError(.t_soa_layout, flow.ast.fileOfExpr(expression), flow.ast.exprSpan(expression), "this erased closure requires an ordinary array result", "return an ordinary array or explicitly convert its result with `mem.to_aos`");
            }
        }
        const facts = out.builder.representation_facts.get(id).?;
        var calls = facts.calls.iterator();
        while (calls.next()) |entry| {
            const expression = entry.key_ptr.*;
            const value = typing.call_index.functionValueOf(typing, expression) orelse continue;
            const target = out.builder.instances.items[entry.value_ptr.index()];
            const signature = typing.get(value.signature).callable;
            const matches = target.array_result == signature.result_storage and for (typing.callableParams(signature), 0..) |param, ordinal| {
                if (target.key.parameterStorage(@intCast(ordinal)) != param.storage) break false;
            } else true;
            if (matches) continue;
            if ((try refused_uses.getOrPut(flow.scratch, expression)).found_existing) continue;
            try sink.addError(.t_soa_layout, flow.ast.fileOfExpr(expression), flow.ast.exprSpan(expression), "this function value requires a columnar callable ABI", "call the function directly or use a wrapper with ordinary array parameters and results");
        }
    }
}

/// Whether `d` is a member of something generic: an implementation with
/// parameters or a parameterised head, or a trait, whose default body has
/// `Self` as a parameter. Such a body has no concrete instance until a call
/// supplies the receiver.
fn isFamilyMember(ast: *const Ast, resolution: *const Resolution, typing: *const Typing, d: DeclId) bool {
    if (resolution.signatures.traitOf(ast, d) != null) return true;
    const implementation = typing.implementationOf(d) orelse return false;
    return ast.declTypeParams(implementation.decl).len > 0 or ast.declHead(implementation.decl).args.len() > 0;
}

/// An interpolation calls one of these library functions for a value whose
/// format spec lays it out. They are found once per program. Discovery and
/// lowering both ask `of`, so the function one reaches is the function the
/// other calls.
pub const LayoutDecls = struct {
    display: DeclId,
    debug: DeclId,
    integer: DeclId,
    float: DeclId,
    float32: DeclId,

    pub fn init(program: *const ExpandedProgram) LayoutDecls {
        return .{
            .display = generatedCall(program, "interpolate_display"),
            .debug = generatedCall(program, "interpolate_debug"),
            .integer = generatedCall(program, "interpolate_integer"),
            .float = generatedCall(program, "interpolate_float"),
            .float32 = generatedCall(program, "interpolate_float32"),
        };
    }

    test "a program's own layout names are not the library's" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const source: @import("../support/source.zig").Source = .{ .path = "layouts.lin", .text =
            \\fn interpolate_display() -> UInt8 { 1 }
            \\fn main() -> UInt8 { interpolate_display() }
        };
        var interner: @import("../support/interner.zig").Interner = .empty;
        var sink = Sink.init(gpa);
        const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
        var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
        var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
        const layouts = LayoutDecls.init(&resolved.expanded);
        try testing.expectEqual(DeclId.none, layouts.display);
        try testing.expectEqual(DeclId.none, layouts.debug);
        try testing.expectEqual(DeclId.none, layouts.integer);
        try testing.expectEqual(DeclId.none, layouts.float);
        try testing.expectEqual(DeclId.none, layouts.float32);
    }

    /// Answer the function that lays out a value of this shape and type in
    /// this format. The shape is the value's concrete type's, so a generic
    /// body lays a number out as a number once it is instantiated with one;
    /// each float type has a function of its own.
    pub fn of(self: LayoutDecls, format: node.InterpolationFormat, shape: types_mod.LayoutShape, value: TypeId) Layout {
        return switch (shape) {
            .integer => .{ .decl = self.integer, .takes_value_type = true },
            .float => .{ .decl = if (value == .f32) self.float32 else self.float, .takes_value_type = false },
            .general => .{ .decl = if (format.debug) self.debug else self.display, .takes_value_type = true },
        };
    }

    test "each shape lays out through its own function" {
        const layouts: LayoutDecls = .{ .display = DeclId.at(1), .debug = DeclId.at(2), .integer = DeclId.at(3), .float = DeclId.at(4), .float32 = DeclId.at(5) };
        const padded: node.InterpolationFormat = .{ .width = 4 };
        const debugged: node.InterpolationFormat = .{ .width = 4, .debug = true };
        try testing.expectEqual(DeclId.at(1), layouts.of(padded, .general, .bool_).decl);
        try testing.expectEqual(DeclId.at(2), layouts.of(debugged, .general, .bool_).decl);
        try testing.expectEqual(DeclId.at(3), layouts.of(debugged, .integer, .u8).decl);
        try testing.expectEqual(DeclId.at(4), layouts.of(padded, .float, .f64).decl);
        try testing.expectEqual(DeclId.at(5), layouts.of(padded, .float, .f32).decl);
        try testing.expect(layouts.of(padded, .integer, .u8).takes_value_type);
        try testing.expect(!layouts.of(padded, .float, .f32).takes_value_type);
    }
};

/// A Layout names the function that lays a value out and says how its type
/// arguments are formed.
pub const Layout = struct {
    decl: DeclId,
    /// This is true when the function's first type parameter is the value's
    /// type. A float's function has none, since its value's type is fixed.
    takes_value_type: bool,

    /// Form the function's type arguments: the value's type where it takes
    /// one, then the writer's, which are the rendering call's own arguments.
    pub fn arguments(self: Layout, gpa: std.mem.Allocator, value: TypeId, rendering: []const TypeId) std.mem.Allocator.Error![]TypeId {
        const first: usize = @intFromBool(self.takes_value_type);
        const out = try gpa.alloc(TypeId, first + rendering.len);
        if (self.takes_value_type) out[0] = value;
        @memcpy(out[first..], rendering);
        return out;
    }

    test "a layout's type arguments put the value's type before the writer's" {
        const gpa = testing.allocator;
        const generic: Layout = .{ .decl = DeclId.at(1), .takes_value_type = true };
        const with_value = try generic.arguments(gpa, .u8, &.{.i64});
        defer gpa.free(with_value);
        try testing.expectEqualSlices(TypeId, &.{ .u8, .i64 }, with_value);
        const fixed: Layout = .{ .decl = DeclId.at(2), .takes_value_type = false };
        const writer_only = try fixed.arguments(gpa, .f64, &.{.i64});
        defer gpa.free(writer_only);
        try testing.expectEqualSlices(TypeId, &.{.i64}, writer_only);
    }
};

// Makes every test build compile the tests `LayoutDecls`, `Layout` and
// `InstanceTable` hold, including a build filtered to one of them, which would
// otherwise never look inside them.
comptime {
    _ = LayoutDecls;
    _ = Layout;
    _ = InstanceTable;
}

pub fn generatedCall(program: *const ExpandedProgram, name: []const u8) DeclId {
    for (generated_calls.table) |call| {
        if (!std.mem.eql(u8, call.name, name)) continue;
        return @import("intrinsics.zig").moduleFunction(program, &program.ast, call.module, call.name);
    }
    return DeclId.none;
}

/// The raw-access declarations lowering replaces, found once per program.
///
/// Identity rather than spelling: a program may declare a function carrying
/// one of these names, and it remains an ordinary call. Finding the library's
/// declarations walks the modules before it reaches `std`, so doing that at
/// every call makes a program with one call per module pay their product.
pub const RawAccesses = @import("intrinsics.zig").RawAccesses;

fn internRoot(
    self: *Instantiation,
    program: *const ExpandedProgram,
    decl: DeclId,
    args: []const TypeId,
) !InstanceId {
    const target = try self.builder.intern(
        .{ .body = .{ .declaration = decl }, .args = args, .self_ty = .poison },
        program,
        &self.pool,
    );
    try self.builder.roots.put(self.builder.gpa, target.id, {});
    return target.id;
}

/// The entry and case dispatchers both settle linear failures after rendering.
fn selectFailureReporter(capability: types_mod.Capability, ordinary: DeclId, owned: DeclId) DeclId {
    return if (capability == .linear) owned else ordinary;
}

pub const EntryReporters = struct {
    ordinary: DeclId = .none,
    owned: DeclId = .none,

    pub fn init(program: *const ExpandedProgram) EntryReporters {
        return .{
            .ordinary = generatedCall(program, "report"),
            .owned = generatedCall(program, "report_owned"),
        };
    }

    pub fn select(self: EntryReporters, capability: types_mod.Capability) DeclId {
        return selectFailureReporter(capability, self.ordinary, self.owned);
    }
};

/// Generated case functions are resolved once per dispatcher. Canonical
/// testing failures have their own status protocol.
pub const CaseReporters = struct {
    ordinary: DeclId,
    owned: DeclId,
    failure: DeclId,
    failure_type: DeclId,
    measurement: DeclId,
    owned_measurement: DeclId,

    pub fn init(program: *const ExpandedProgram) CaseReporters {
        return .{
            .ordinary = generatedCall(program, "ran"),
            .owned = generatedCall(program, "ran_owned"),
            .failure = generatedCall(program, "ran_failure"),
            .failure_type = @import("intrinsics.zig").structIn(program, &program.ast, "testing", "Failure"),
            .measurement = generatedCall(program, "report_measurement"),
            .owned_measurement = generatedCall(program, "report_owned_measurement"),
        };
    }

    pub fn isFailure(self: CaseReporters, typing: *const Typing, failure: TypeId) bool {
        return self.failure_type != .none and typing.declOfType(failure) == self.failure_type;
    }

    pub fn arguments(self: CaseReporters, benchmark: bool, typing: *const Typing, failure: *const TypeId) []const TypeId {
        return if (!benchmark and self.isFailure(typing, failure.*)) &.{} else failure[0..1];
    }

    pub fn select(self: CaseReporters, benchmark: bool, typing: *const Typing, failure: TypeId) DeclId {
        if (!benchmark and self.isFailure(typing, failure)) return self.failure;
        return if (benchmark)
            selectFailureReporter(typing.capabilityOf(failure), self.measurement, self.owned_measurement)
        else
            selectFailureReporter(typing.capabilityOf(failure), self.ordinary, self.owned);
    }
};

fn seedDispatcher(
    self: *Instantiation,
    program: *const ExpandedProgram,
    typing: *const Typing,
    cases: []const Resolution.Test,
) !void {
    const selected = generatedCall(program, "selected");
    const reporters = CaseReporters.init(program);
    for (cases) |test_case| {
        if (selected != DeclId.none) _ = try internRoot(self, program, selected, &.{});
        _ = try internRoot(self, program, test_case.decl, &.{});

        const answer = typing.declReturn(test_case.decl);
        const bad = typing.failureVariantOf(answer) orelse continue;
        if (typing.variantFieldCount(answer, bad) == 0) continue;
        const held = typing.variantFieldType(answer, bad, 0);
        const reporter = reporters.select(program.ast.declIsBenchmark(test_case.decl), typing, held);
        if (reporter != .none) _ = try internRoot(self, program, reporter, reporters.arguments(program.ast.declIsBenchmark(test_case.decl), typing, &held));
    }
    const no_such_test = generatedCall(program, "no_such_test");
    if (no_such_test != DeclId.none) _ = try internRoot(self, program, no_such_test, &.{});
}

const SourceBody = struct {
    decl: DeclId,
    body: ExprId,
    params: []const BindingId,
    captures: []const @import("resolve.zig").ResolvedCapture = &.{},
    returns: TypeId,
    signature: TypeId,

    fn inputCount(self: SourceBody) usize {
        return self.params.len + self.captures.len;
    }

    fn inputBinding(self: SourceBody, ordinal: usize) BindingId {
        return if (ordinal < self.params.len) self.params[ordinal] else self.captures[ordinal - self.params.len].binding;
    }
};

fn sourceBody(ast: *const Ast, resolution: *const Resolution, typing: *const Typing, key: InstanceKey) ?SourceBody {
    return switch (key.body) {
        .closure_release, .erased_entry, .erased_settle, .built_in => return null,
        .declaration => |decl| .{
            .decl = decl,
            .body = ast.declBody(decl),
            .params = resolution.parametersOf(decl),
            .returns = typing.declReturn(decl),
            .signature = typing.declSignature(decl),
        },
        .closure => |closure| blk: {
            const descriptor = typing.closureOf(closure);
            const signature = typing.get(descriptor.signature).callable;
            break :blk .{
                .decl = descriptor.enclosing,
                .body = descriptor.body,
                .params = resolution.closureParameters(closure),
                .captures = resolution.closureCaptures(closure),
                .returns = signature.result,
                .signature = descriptor.signature,
            };
        },
        .constructor => |constructor| blk: {
            const value = typing.call_index.functionValueOf(typing, constructor.expr).?;
            break :blk .{
                .decl = constructor.enclosing,
                .body = .none,
                .params = &.{},
                .returns = typing.get(value.signature).callable.result,
                .signature = value.signature,
            };
        },
    };
}

fn discoverReporting(
    gpa: std.mem.Allocator,
    ast: *const Ast,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    pool: *Typing.Builder,
    builder: *TableBuilder,
    from: InstanceId,
    disposals: *const DisposalPlan,
    sink: *Sink,
) !void {
    builder.discovery_visits += 1;
    // Initial discovery is an ordered worklist, not recursive body discovery.
    // Every body contributes only its own actual non-call references.
    std.debug.assert(builder.reference_ranges.items.len == from.index());
    const first: u32 = @intCast(builder.reference_targets.items.len);
    try builder.reference_ranges.append(gpa, .{ .start = first, .end = first });
    defer builder.reference_ranges.items[from.index()].end = @intCast(builder.reference_targets.items.len);
    const key = builder.instances.items[from.index()].key;
    _ = try RepresentationFacts.insert(gpa, &builder.representation_facts, from);
    if (key.body == .closure_release) {
        const closure_type = key.body.closure_release;
        const metadata = pool.closure_release.?;
        const signature = try pool.internCallable(&.{.{ .spelling = "self", .convention = .sink, .ty = closure_type, .default = .absent }}, .unit, &.{}, .read);
        // A structural function value owns no field, so its release calls nothing.
        const closure = switch (pool.get(closure_type)) {
            .closure => |closure| closure,
            else => {
                try builder.release_plans.put(gpa, from, .{ .signature = signature, .calls = &.{} });
                return;
            },
        };
        const owned_fields = typing.closureOf(closure.closure).owned_fields;
        var calls: std.ArrayList(ClosureReleaseCall) = .empty;
        defer calls.deinit(gpa);
        var remaining = owned_fields.len;
        while (remaining != 0) {
            remaining -= 1;
            const field = owned_fields[remaining];
            const field_type = pool.view().fieldType(closure.environment, field.index());
            const choice = try pool.implementationChoice(metadata.trait, &.{}, field_type) orelse {
                const expr = typing.closureOf(closure.closure).expr;
                try reportMissingImplementation(gpa, sink, ast, pool, metadata.trait, &.{}, field_type, ast.fileOfExpr(expr), ast.exprSpan(expr), typecheck.missing_at_instantiation);
                return;
            };
            const view = pool.view();
            const selected = selectedMember(ast, &view, choice, metadata.member) orelse
                @panic("compiler defect: releasable capture has no Release body");
            const target = try builder.intern(.{ .body = selected.body, .args = &.{}, .self_ty = selected.self_ty, .impl_args = selected.impl_args }, program, pool);
            try builder.reference_targets.append(gpa, target.id);
            try calls.append(gpa, .{ .field = field, .callee = target.id });
        }
        const recorded = try calls.toOwnedSlice(gpa);
        errdefer gpa.free(recorded);
        try builder.release_plans.put(gpa, from, .{ .signature = signature, .calls = recorded });
        return;
    }
    switch (key.body) {
        // The entry calls the stored callable. A closure's body is its own
        // instance; a function value is called through its address, which
        // names no body here.
        .erased_entry => |entry| {
            _ = try pool.closureEntrySignature(entry.signature);
            switch (pool.get(entry.callable)) {
                .closure => |closure| {
                    try pool.prepareClosureBodySignature(entry.callable);
                    const target = try builder.intern(closureKey(pool, closure), program, pool);
                    try builder.reference_targets.append(gpa, target.id);
                },
                .callable => {},
                // Only a closure and a function value satisfy a callable bound.
                else => @panic("compiler defect: an erased closure stores a callable of no known kind"),
            }
            return;
        },
        // The release reads the stored callable out and releases it through
        // the supplier every closure and function value releases through.
        .erased_settle => |callable| {
            const target = try builder.intern(.{ .body = .{ .closure_release = callable }, .args = &.{}, .self_ty = .poison }, program, pool);
            try builder.reference_targets.append(gpa, target.id);
            return;
        },
        // A built-in operation calls nothing. Its signature is read through
        // its receiver here, while the pool may still grow, so lowering finds
        // it interned.
        .built_in => |built_in| {
            _ = try builtInSignature(ast, typing, pool, built_in);
            return;
        },
        else => {},
    }
    const source = sourceBody(ast, resolution, typing, key) orelse return;
    if (builder.formatting == null) builder.formatting = FormattingDecls.init(ast, resolution);
    if (builder.layouts == null) builder.layouts = LayoutDecls.init(program);

    const parameters = typecheck.bodyParametersOf(ast, resolution, typing, source.decl);
    const instance = try parameters.instantiation(gpa, key.body, source.decl, key.args, key.self_ty, key.impl_args);
    defer gpa.free(instance.args);

    var walk: Discovery = .{
        .gpa = gpa,
        .ast = ast,
        .program = program,
        .resolution = resolution,
        .typing = typing,
        .pool = pool,
        .table = builder,
        .calls = &typing.call_index,
        .raw_accesses = typing.raw_accesses,
        .formatting = builder.formatting.?,
        .layouts = builder.layouts.?,
        .sink = sink,
        .disposals = disposals,
        .instance = instance,
        .owner = from,
    };
    defer walk.splices.deinit(gpa);
    defer walk.active_projections.deinit(gpa);

    // Emission reads a concrete signature before it reaches the body. Settle
    // both halves here so the sealed pool already contains every handle the
    // function header names.
    const answer = try walk.through(source.returns);
    if (qualifiedResultStorage(ast, resolution, typing, key)) |required| {
        builder.reaches_physical_result = true;
        if (required.isGrowableColumnar()) builder.has_growable_construction = true;
        if (answer != .poison and !try prepareQualifiedStorage(pool, typing, answer, required)) {
            const written = ast.declReturnRef(source.decl);
            try sink.addError(.t_soa_layout, ast.fileOf(written.at), ast.tokenSpan(written.at), "this qualified result requires owned, copyable records with a representable column layout", qualifiedSignatureHelp(required));
        }
    }
    _ = try walk.through(source.signature);
    if (key.body == .closure) {
        const descriptor = typing.closureOf(key.body.closure);
        const authored = typing.exprType(descriptor.expr);
        if (typing.get(authored) == .closure) {
            const concrete = try walk.through(authored);
            try pool.prepareClosureBodySignature(concrete);
        }
    }
    for (source.params) |parameter| {
        const concrete = try walk.through(typing.bindingType(parameter));
        const ordinal = resolution.paramIndexOf(parameter);
        if (key.body == .declaration and typecheck.qualifiedParameter(ast, resolution, source.decl, ordinal) and
            concrete != .poison)
        {
            const required = typecheck.writtenColumnarStorage(typing.raw_accesses, pool.view(), concrete).?;
            if (!try prepareQualifiedStorage(pool, typing, concrete, required)) {
                const written = ast.declParams(source.decl)[ordinal].written;
                try sink.addError(.t_soa_layout, ast.fileOf(written.at), ast.tokenSpan(written.at), "this qualified parameter requires owned, copyable records with a representable column layout", qualifiedSignatureHelp(required));
            }
        }
    }

    // Entry guards contribute exactly the same concrete dependencies as
    // ordinary expressions, under their accepted authored lexical scope.
    if (try preconditions.EntryScope.init(gpa, ast, resolution, typing, pool, instance)) |entry_scope| {
        var scope = entry_scope;
        defer scope.deinit(gpa);
        const saved = walk.instance;
        walk.instance = scope.instance;
        defer walk.instance = saved;
        for (ast.declPreconditions(scope.owner)) |requirement| try walk.expr(requirement.condition);
    }
    if (source.body != ExprId.none) try walk.expr(source.body);
}

const Discovery = struct {
    gpa: std.mem.Allocator,
    ast: *const Ast,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    pool: *Typing.Builder,
    table: *TableBuilder,
    calls: *const CallIndex,
    raw_accesses: RawAccesses,
    formatting: FormattingDecls,
    layouts: LayoutDecls,
    sink: *Sink,
    instance: types_mod.Instantiation,
    owner: InstanceId,
    disposals: *const DisposalPlan,
    placing: bool = false,
    splices: ProjectionSlots(types_mod.Instantiation, void) = .{},
    projection_write: bool = false,
    projection_floor: usize = 0,
    active_projections: std.ArrayList(struct { member: DeclId, receiver: TypeId }) = .empty,

    fn through(self: *Discovery, ty: TypeId) !TypeId {
        return self.instance.through(self.pool, ty);
    }

    fn reference(self: *Discovery, key: InstanceKey) std.mem.Allocator.Error!InstanceId {
        const target = try self.table.intern(key, self.program, self.pool);
        try self.table.reference_targets.append(self.gpa, target.id);
        return target.id;
    }

    /// Physical layout evidence for known arguments. A parameter reads the
    /// ABI of this instance; an annotated local reads its checked binding.
    fn knownColumnarArgument(self: *const Discovery, expression: ExprId) ?types_mod.ArrayStorage {
        var at = self.ast.withoutGroups(expression);
        while (self.ast.exprTag(at) == .marked or self.ast.exprTag(at) == .copy_)
            at = self.ast.withoutGroups(self.ast.unaryOperand(at));
        if (self.ast.exprTag(at) != .name_ref and self.ast.exprTag(at) != .param_argument) return null;
        const key = self.table.instances.items[self.owner.index()].key;
        const storage = bindingArrayStorage(self.typing, self.resolution, key, self.resolution.targetOf(at)) orelse return null;
        return if (storage == .ordinary) null else storage;
    }

    fn internCalled(self: *Discovery, expression: ExprId, key: InstanceKey) !void {
        var formed = key;
        var layouts: std.ArrayList(InstanceKey.ParameterLayout) = .empty;
        defer layouts.deinit(self.gpa);
        if (self.typing.columnar_bindings.count() != 0 and
            (key.body == .closure or (key.body == .declaration and !self.ast.declIsExtern(key.body.declaration) and !self.ast.declIsExport(key.body.declaration))))
        {
            if (self.calls.callOf(self.typing, expression)) |normal| {
                const parameters = self.typing.callableParams(self.typing.get(normal.signature).callable);
                for (normal.args, 0..) |argument, ordinal| {
                    const required = key.body == .declaration and typecheck.qualifiedParameter(self.ast, self.resolution, key.body.declaration, ordinal);
                    const storage = if (required) required: {
                        const ty = try self.through(parameters[ordinal].ty);
                        break :required typecheck.writtenColumnarStorage(self.typing.raw_accesses, self.pool.view(), ty) orelse continue;
                    } else if (argument != .none)
                        self.knownColumnarArgument(argument) orelse continue
                    else
                        continue;
                    try layouts.append(self.gpa, .{ .ordinal = @intCast(ordinal), .storage = storage });
                }
                formed.parameter_layouts = layouts.items;
            }
        }
        if (self.calls.functionValueOf(self.typing, expression)) |value| {
            const signature = self.typing.get(value.signature).callable;
            for (self.typing.callableParams(signature), 0..) |param, ordinal| {
                if (param.storage == .ordinary) continue;
                try layouts.append(self.gpa, .{ .ordinal = @intCast(ordinal), .storage = param.storage });
            }
            formed.parameter_layouts = layouts.items;
        }
        const target = try self.table.intern(formed, self.program, self.pool);
        const facts = self.table.representation_facts.get(self.owner).?;
        try facts.calls.put(self.gpa, expression, target.id);
    }

    fn schedulesAt(self: *Discovery, exit: ExprId) std.mem.Allocator.Error!void {
        if (self.placing) return;
        self.placing = true;
        defer self.placing = false;
        for (self.disposals.schedulesAt(exit)) |expression| try self.expr(expression);
    }

    fn block(self: *Discovery, id: ExprId) std.mem.Allocator.Error!void {
        const block_node = self.ast.blockOf(id);

        for (self.ast.blockStmts(block_node)) |stmt| {
            const data = self.ast.stmtData(stmt);
            switch (self.ast.stmtTag(stmt)) {
                .err => {},
                .defer_stmt, .defer_release => {},
                .let_decl, .let_destructure, .let_read_destructure, .expr_stmt => if (data.init != ExprId.none)
                    try self.expr(data.init),
            }
        }
        if (block_node.tail != ExprId.none) try self.expr(block_node.tail);
        try self.schedulesAt(id);
    }

    fn expr(self: *Discovery, id: ExprId) std.mem.Allocator.Error!void {
        if (id == ExprId.none) return;
        if (self.splices.reached(self.ast, self.resolution, id)) |at| return self.readSplice(at);

        // Every reached expression is emitted at its concrete type. Settling
        // it is discovery work even where the expression contributes no call
        // key of its own.
        const concrete = try self.through(self.typing.exprType(id));

        // A checked constant contributes its retained value and concrete type,
        // with no calls or dependencies left to discover in its initializer.
        if (self.typing.constantValue(self.resolution.targetOf(id)) != null) return;

        if (self.calls.functionValueOf(self.typing, id)) |value| {
            switch (value.target) {
                .constructor => |constructor| {
                    _ = try self.reference(.{ .body = .{ .constructor = constructor }, .args = self.instance.args, .self_ty = self.instance.self_ty, .impl_args = self.instance.impl_args });
                },
                .closure => try self.closureReached(value.closure_type, id),
                .declared => |decl| {
                    const args = try self.gpa.alloc(TypeId, value.type_args.len);
                    defer self.gpa.free(args);
                    for (value.type_args, 0..) |arg, i| args[i] = try self.through(arg);
                    const body: SelectedMember = if (value.implementation) |record|
                        try self.implementedBody(decl, record, id, true) orelse return
                    else
                        .{ .body = .{ .declaration = decl }, .self_ty = .poison, .impl_args = &.{} };
                    // A generated body, such as a closure's release, takes no
                    // arguments of its own.
                    const own: []const TypeId = if (body.body == .declaration) args else &.{};
                    try self.internCalled(id, .{ .body = body.body, .args = own, .self_ty = body.self_ty, .impl_args = body.impl_args });
                },
            }
            return;
        }

        const tag = self.ast.exprTag(id);
        switch (tag) {
            .err,
            .int_literal,
            .float_literal,
            .str_literal,
            .embed,
            .embed_bytes,
            .bool_literal,
            .unit_literal,
            .name_ref,
            .param_argument,
            .reflection_root,
            .caller_location,
            .struct_pattern,
            .tuple_pattern,
            => {},

            .lambda => for (self.ast.lambda(id).captures) |capture| {
                try self.expr(capture.source);
                if (capture.source == .none) continue;
                const held = try self.through(self.typing.exprType(capture.source));
                const receiver = self.pool.view().observedReceiver(held).receiver;
                try self.requireArrayStorage(capture.source, .{ .ty = receiver, .array = .ordinary }, .capture);
                if (capture.convention != .sink) try self.requireRowObservation(capture.source);
            },

            .block => try self.block(id),
            .conditional => {
                const c = self.ast.conditional(id);
                try self.expr(c.cond);
                try self.expr(c.then);
                if (c.otherwise != ExprId.none) try self.expr(c.otherwise);
            },
            .while_ => {
                const pair = self.ast.binary(id);
                try self.expr(pair.lhs);
                try self.expr(pair.rhs);
            },
            .loop_ => {
                try self.expr(self.ast.unaryOperand(id));
            },
            .return_ => {
                try self.expr(self.ast.unaryOperand(id));
                try self.schedulesAt(id);
                try self.entryReport();
            },
            .break_ => {
                try self.expr(self.ast.unaryOperand(id));
                try self.schedulesAt(id);
            },
            .try_ => {
                try self.expr(self.ast.unaryOperand(id));
                // The failing edge leaves the function before the success edge
                // resumes, which is the order lowering emits those blocks. A
                // converted error is built before the scheduled operations run,
                // as the operand of a `return` is.
                if (self.typing.try_conversions.get(id)) |conversion| try self.errorConversion(conversion, id);
                try self.schedulesAt(id);
                try self.entryReport();
            },
            .continue_ => {
                try self.schedulesAt(id);
            },

            .assign, .add_assign, .sub_assign, .mul_assign, .div_assign, .rem_assign => {
                const pair = self.ast.binary(id);
                try self.expr(pair.rhs);
                try self.expr(pair.lhs);
            },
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
            .logical_and,
            .logical_or,
            => {
                const pair = self.ast.binary(id);
                try self.expr(pair.lhs);
                try self.expr(pair.rhs);
            },
            .index => if (self.calls.projectionOf(self.typing, id)) |found|
                try self.projected(id, found)
            else {
                const pair = self.ast.binary(id);
                try self.expr(pair.lhs);
                if (self.calls.rangePlaceOf(self.typing, id) != null) {
                    const array = try self.through(self.typing.exprType(pair.lhs));
                    try self.requireArrayStorage(pair.lhs, .{ .ty = array, .array = .ordinary }, .row_slice);
                }
                const write = self.projection_write;
                self.projection_write = false;
                defer self.projection_write = write;
                try self.expr(pair.rhs);
            },
            .eq, .ne, .lt, .le, .gt, .ge => {
                const pair = self.ast.binary(id);
                try self.expr(pair.lhs);
                try self.expr(pair.rhs);
                try self.comparison(id, tag, pair.lhs);
            },
            .range => {
                const ends = self.ast.rangeEnds(id);
                try self.expr(ends.lhs);
                try self.expr(ends.rhs);
            },
            .grouped, .bit_not, .negate, .not, .marked, .field, .dereference, .copy_, .panic, .from_end => try self.expr(self.ast.unaryOperand(id)),
            .borrow => {
                const operand = self.ast.unaryOperand(id);
                try self.expr(operand);
                try self.requireRowObservation(operand);
            },
            .panic_at => {
                const operands = self.ast.binary(id);
                try self.expr(operands.lhs);
                try self.expr(operands.rhs);
            },
            .variant_ref => {},

            .interp => for (self.ast.interpolation(id).pieces) |part| try self.expr(part),
            .array_literal => for (self.ast.call(id).args) |part| {
                try self.expr(part);
                if (self.pool.get(concrete) == .array) try self.requireArrayStorage(part, .{ .ty = self.pool.get(concrete).array.element, .array = .ordinary }, .element);
            },
            .tuple_literal => {
                try self.pool.ensureFilled(concrete);
                for (self.ast.call(id).args, 0..) |part, index| {
                    try self.expr(part);
                    if (self.pool.get(concrete) == .struct_) try self.requireArrayStorage(part, self.pool.view().fieldStorage(concrete, @intCast(index)), .field);
                }
            },
            .struct_literal => {
                try self.pool.ensureFilled(concrete);
                const fields = self.ast.call(id).args;
                var i: usize = 1;
                while (i < fields.len) : (i += 2) {
                    try self.expr(fields[i]);
                    if (self.pool.get(concrete) != .struct_) continue;
                    const field = self.typing.fieldSelection(self.ast.exprMain(fields[i - 1])) orelse continue;
                    try self.requireArrayStorage(fields[i], self.pool.view().fieldStorage(concrete, field.field.index()), .field);
                }
                if (self.ast.structLiteralBase(id)) |base| try self.expr(base);
            },
            .unwrap_else => {
                const u = self.ast.unwrapElse(id);
                try self.expr(u.operand);
                try self.expr(u.body);
            },
            .match_, .match_read => {
                const match = self.ast.call(id);
                try self.expr(match.callee);
                if (tag == .match_read) try self.requireRowObservation(match.callee);
                var i: usize = 1;
                while (i < match.args.len) : (i += 2) try self.expr(match.args[i]);
            },
            .for_, .for_read, .for_inout => {
                const loop = self.ast.call(id);
                try self.walkFor(id, tag, loop.callee);
                if (loop.args.len > 1) try self.expr(loop.args[1]);
            },
            .call => try self.call(id),
        }
    }

    /// Walks what the site wrote in a slot, the first time the path names it.
    fn readSplice(self: *Discovery, at: usize) std.mem.Allocator.Error!void {
        const slot = self.splices.items.items[at];
        if (slot.read) return;
        const entered = self.splices.enter(at, &self.instance);
        defer self.splices.leave(entered, &self.instance);
        if (slot.wrote != ExprId.none) try self.projectionOperand(slot.wrote);
    }

    /// Site operands are evaluated outside the projection path they fill.
    fn projectionOperand(self: *Discovery, at: ExprId) std.mem.Allocator.Error!void {
        const floor = self.projection_floor;
        const write = self.projection_write;
        self.projection_floor = self.active_projections.items.len;
        self.projection_write = false;
        defer {
            self.projection_floor = floor;
            self.projection_write = write;
        }
        try self.expr(at);
    }

    fn projected(self: *Discovery, id: ExprId, found: types_mod.Expansion) std.mem.Allocator.Error!void {
        const pair = self.ast.binary(id);
        const receiver = try self.through(self.typing.exprType(pair.lhs));
        try self.splicedPath(found, pair.lhs, pair.rhs, receiver);
    }

    /// Walks the path a routed bracket becomes. Its two site expressions are
    /// slots: each runs where the path first names it, and an unused one runs
    /// after the path, in receiver/index order. That is lowering's splice
    /// order, including through composed projections.
    fn splicedPath(
        self: *Discovery,
        found: types_mod.Expansion,
        receiver: ExprId,
        index: ExprId,
        receiver_ty: TypeId,
    ) std.mem.Allocator.Error!void {
        const writable = self.projection_write or found.requires_write;
        if (writable and !found.writable) {
            try self.sink.addError(.n_immutable, self.ast.fileOf(self.ast.declName(found.member)), self.ast.declSpan(found.member), "an indexed write reaches a read-only projection", "the concrete backing implementation must permit mutation");
            return;
        }
        const direct_bound = if (found.delegation) |forward| forward.field == null else false;
        if (!direct_bound) for (self.active_projections.items[self.projection_floor..]) |active| {
            if (active.member == found.member and active.receiver == receiver_ty) {
                try self.sink.addError(.t_projection, self.ast.fileOf(self.ast.declName(found.member)), self.ast.declSpan(found.member), "a concrete delegated projection reaches itself", "break the projection cycle");
                return;
            }
        };
        if (!direct_bound) try self.active_projections.append(self.gpa, .{ .member = found.member, .receiver = receiver_ty });
        defer if (!direct_bound) {
            _ = self.active_projections.pop();
        };
        const previous_write = self.projection_write;
        self.projection_write = writable;
        defer self.projection_write = previous_write;
        if (found.delegation) |delegation| {
            if (receiver != .none) try self.projectionOperand(receiver);
            if (index != .none) try self.projectionOperand(index);
            const route = try delegatedRoute(self.gpa, self.pool, self.typing, self.instance, found, delegation, receiver_ty);
            defer route.deinit(self.gpa);
            if (route.backing) |backing| try self.splicedPath(backing, .none, .none, route.field_ty);
            return;
        }
        const mark = self.splices.mark();
        defer self.splices.close(mark);

        _ = try self.splices.open(self.gpa, mark, BindingId.at(found.receiver), receiver, self.instance, {});
        if (found.index != types_mod.Expansion.no_binding) {
            _ = try self.splices.open(self.gpa, mark, BindingId.at(found.index), index, self.instance, {});
        }

        const bound = try self.gpa.alloc(TypeId, found.impl_args.len);
        defer self.gpa.free(bound);
        for (found.impl_args, bound) |written, *settled| settled.* = try self.through(written);
        const member_instance = try typecheck.bodyParametersOf(self.ast, self.resolution, self.typing, found.member).splicedAt(self.gpa, found.member, receiver_ty, bound);
        defer self.gpa.free(member_instance.args);

        const saved = self.instance;
        {
            self.instance = member_instance;
            defer self.instance = saved;
            try self.expr(found.path);
        }

        var at = mark;
        while (at < self.splices.mark()) : (at += 1) try self.readSplice(at);
    }

    /// Interns the closure instance a value of `written` runs as, read at this
    /// instance; a value of any other callable type names no body here.
    fn closureReached(self: *Discovery, written: TypeId, call_expression: ?ExprId) std.mem.Allocator.Error!void {
        const concrete = try self.through(written);
        switch (self.pool.get(concrete)) {
            .closure => |closure| {
                const key = closureKey(self.pool, closure);
                if (call_expression) |expression|
                    try self.internCalled(expression, key)
                else
                    _ = try self.reference(key);
            },
            else => {},
        }
    }

    fn retainStorageUse(self: *Discovery, use: ArrayStorageUse) !void {
        const entry = try self.table.array_storage_uses.getOrPut(self.gpa, self.owner);
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        try entry.value_ptr.append(self.gpa, use);
    }

    fn requireArrayStorage(self: *Discovery, value: ExprId, storage: types_mod.StorageType, kind: @FieldType(ArrayStorageUse, "kind")) !void {
        const types = self.pool.view();
        if (columnarRowType(types, storage.ty)) |row| {
            if (self.pool.get(row).struct_.ownership_policy != .copyable) return;
        } else {
            if (!self.table.has_growable_construction) return;
            switch (kind) {
                .field, .element, .variant_payload, .newtype_base, .capture, .row_walk => {},
                else => return,
            }
            if (!columnarCollectionCandidate(types, storage.ty)) return;
        }
        try self.retainStorageUse(.{ .at = value, .array = value, .required = storage.array, .kind = kind });
    }

    fn requireRowObservation(self: *Discovery, operand: ExprId) !void {
        if (try columnarRowBase(self.ast, self.typing, self.pool, self.instance, operand, self.table.has_growable_construction)) |base|
            try self.retainStorageUse(.{ .at = self.ast.withoutGroups(operand), .array = base, .kind = .row_observation });
    }

    fn recordFixedABIArguments(self: *Discovery, call_row: types_mod.NormalizedCall) !void {
        const signature = self.typing.get(call_row.signature).callable;
        for (call_row.args, self.typing.callableParams(signature)) |argument, param| {
            if (argument == .none) continue;
            const held = try self.through(self.typing.exprType(argument));
            const types = self.pool.view();
            const receiver = types.observedReceiver(held).receiver;
            if (self.table.has_growable_construction and columnarCollectionCandidate(types, receiver)) {
                try self.retainStorageUse(.{ .at = argument, .array = argument, .required = param.storage, .kind = .callable_abi });
            } else {
                try self.requireArrayStorage(argument, .{ .ty = receiver, .array = param.storage }, .callable_abi);
            }
        }
    }

    fn prepareGpuRowSubmission(self: *Discovery, normal: types_mod.NormalizedCall, mode: types_mod.ArrayStorage) !bool {
        const value = self.calls.functionValueOf(self.typing, self.ast.withoutGroups(normal.args[2])) orelse return false;
        if (value.target != .declared or value.implementation != null or value.type_args.len != 0) return false;
        const callback = value.target.declared;
        if (self.ast.declIsExtern(callback) or self.resolution.implEnclosing(callback) != .none) return false;
        const bindings = self.resolution.parametersOf(callback);
        if (bindings.len != 1) return false;
        const fields = try self.gpuRowFields(bindings[0]) orelse return false;

        const signature = self.typing.get(value.signature).callable;
        const row = self.typing.callableParams(signature)[0].ty;
        if (self.pool.get(row) != .struct_) return false;
        const left = self.pool.view().fieldStorage(row, fields[0].index());
        const right = self.pool.view().fieldStorage(row, fields[1].index());
        if (left.array != .ordinary or right.array != .ordinary or !Typing.gpuElementType(left.ty) or
            !Typing.gpuElementType(right.ty) or !Typing.gpuElementType(signature.result)) return false;

        const submit_columns = self.table.gpu_submit_columns;
        if (submit_columns == .none) return false;
        const arguments = [3]TypeId{ left.ty, right.ty, signature.result };
        const params = [_]types_mod.CallableParam{
            .{ .spelling = "left", .convention = .read, .ty = left.ty, .default = .absent },
            .{ .spelling = "right", .convention = .read, .ty = right.ty, .default = .absent },
        };
        const scalar_signature = try self.pool.internCallable(&params, signature.result, &.{}, .read);
        const slice = self.raw_accesses.slice;
        const slice_template = self.pool.typeOfDecl(slice) orelse return false;
        const slices = [2]TypeId{
            try self.pool.instantiate(slice_template, slice, &.{left.ty}),
            try self.pool.instantiate(slice_template, slice, &.{right.ty}),
        };
        try self.table.gpu_row_submissions.put(self.gpa, normal.at, .{
            .submit_columns = submit_columns,
            .inputs = fields,
            .slice_types = slices,
            .arguments = arguments,
            .scalar_signature = scalar_signature,
        });
        try self.retainStorageUse(.{ .at = normal.args[1], .array = normal.args[1], .required = mode, .kind = .callable_abi });
        _ = try self.reference(.{ .body = .{ .declaration = submit_columns }, .args = &arguments, .self_ty = .poison });
        return true;
    }

    // Build the candidate index once. MIR independently proves that the row
    // is only used through those reads before constructing a device adapter.
    fn gpuRowFields(self: *Discovery, binding: BindingId) !?[2]types_mod.FieldOrdinal {
        if (self.table.gpu_row_fields == null) {
            var fields: std.AutoHashMapUnmanaged(BindingId, GpuRowSubmission.Fields) = .empty;
            errdefer fields.deinit(self.gpa);
            var projections = self.typing.place_projections.valueIterator();
            while (projections.next()) |projection| {
                const field = projection.field orelse continue;
                if (projection.column or projection.observations != 0) continue;
                const base = self.ast.withoutGroups(projection.base);
                if (!self.ast.refersToBinding(base)) continue;
                const source = self.resolution.targetOf(base);
                if (source == .none or self.resolution.kindOf(source) != .parameter) continue;
                const entry = try fields.getOrPut(self.gpa, source);
                if (!entry.found_existing) entry.value_ptr.* = .{};
                entry.value_ptr.note(field);
            }
            self.table.gpu_row_fields = fields;
        }
        const fields = self.table.gpu_row_fields.?.get(binding) orelse return null;
        return fields.ordered();
    }

    fn call(self: *Discovery, id: ExprId) std.mem.Allocator.Error!void {
        const call_node = self.ast.call(id);
        const normal = self.calls.callOf(self.typing, id) orelse {
            for (call_node.args) |arg| try self.expr(arg);
            if (@import("resolve.zig").constructionOf(self.ast, self.resolution, id) != null and call_node.args.len == 1) {
                const operand = call_node.args[0];
                const ty = try self.through(self.typing.exprType(operand));
                try self.requireArrayStorage(operand, .{ .ty = ty, .array = .ordinary }, .newtype_base);
                return;
            }
            const variant = types_mod.variantOrdinalOf(&self.resolution.variant_ordinals, &self.typing.variant_uses, self.ast.withoutGroups(call_node.callee)) orelse return;
            const carrier = try self.through(self.typing.exprType(id));
            if (self.pool.get(carrier) != .enum_) return;
            for (call_node.args, 0..) |arg, index| {
                const ty = try self.pool.variantFieldType(carrier, variant, @intCast(index));
                if (self.table.has_growable_construction) {
                    const types = self.pool.view();
                    if (types.columnarSumPayload(carrier)) |payload| {
                        if (payload.variant == variant and columnarCollectionCandidate(types, carrier)) continue;
                    }
                }
                try self.requireArrayStorage(arg, .{ .ty = ty, .array = .ordinary }, .variant_payload);
            }
            return;
        };
        if (normal.target.calleeIsValue()) try self.expr(call_node.callee);
        for (normal.args) |arg| {
            if (arg != ExprId.none) try self.expr(arg);
        }

        const named = switch (normal.target) {
            .closure_recovery, .array_length => return,
            .array_view => {
                const receiver = try self.through(normal.receiver_adjustments[0].?.receiver);
                const row = columnarRowType(self.pool.view(), receiver) orelse return;
                if (self.pool.get(row).struct_.ownership_policy == .copyable)
                    try self.retainStorageUse(.{ .at = id, .array = normal.args[0], .kind = .row_slice });
                return;
            },
            .declared => |decl| decl,
            .closure => return self.closureReached(self.typing.exprType(call_node.callee), id),
            // A callable typed by a generic parameter reaches the closure body
            // that parameter settles to; any other callable is called
            // indirectly and names no body.
            .generic_callable => |parameter| {
                const concrete = try self.through(parameter);
                switch (self.pool.get(concrete)) {
                    .closure => return self.closureReached(parameter, id),
                    .callable => {
                        try self.table.fixed_generic_calls.put(self.gpa, .{ .instance = self.owner, .expr = id }, {});
                        try self.recordFixedABIArguments(normal);
                    },
                    else => {},
                }
                return;
            },
            .indirect, .erased => {
                try self.recordFixedABIArguments(normal);
                return;
            },
        };
        if ((named == self.table.gpu_submit_rows or named == self.table.gpu_submit_view_rows) and
            try self.prepareGpuRowSubmission(normal, .columnar_range)) return;
        if (named == self.table.gpu_submit_vector_rows and try self.prepareGpuRowSubmission(normal, .columnar_vec)) return;
        if (try self.renderedInterpolation(id, named)) return;
        try self.checkConstantPreconditions(normal, named);

        var decl = named;
        var held = TypeId.poison;
        var impl_args: []const TypeId = &.{};
        if (normal.selection.implementation) |record| {
            const body = try self.implementedBody(named, record, id, false) orelse return;
            switch (body.body) {
                .declaration => |member| decl = member,
                else => {
                    _ = try self.reference(.{ .body = body.body, .args = &.{}, .self_ty = .poison });
                    return;
                },
            }
            held = body.self_ty;
            impl_args = body.impl_args;
        }

        // The raw access declarations are compiler intrinsics. Lowering
        // replaces their calls with checked accesses before asking `Mono` for
        // an id, so they contribute no instance to the ordered set.
        if (self.raw_accesses.processText(decl)) |source| {
            for ([_]DeclId{ source.count, source.entry }) |runtime_decl| {
                if (runtime_decl == .none) continue;
                _ = try self.reference(.{ .body = .{ .declaration = runtime_decl }, .args = &.{}, .self_ty = .poison });
            }
        }
        if (decl == self.raw_accesses.slot_relocate_rows) {
            _ = try self.reference(.{ .body = .{ .declaration = self.raw_accesses.row_relocate_runtime }, .args = &.{}, .self_ty = .poison });
        }
        // A call to an `extern` answering `ffi.Errno` is followed by the
        // runtime's read of `errno`.
        if (self.ast.declIsExtern(decl) and self.raw_accesses.errno_read != .none and
            try self.raw_accesses.errnoSignature(self.gpa, self.pool, self.typing.declSignature(decl)) != null)
        {
            _ = try self.reference(.{ .body = .{ .declaration = self.raw_accesses.errno_read }, .args = &.{}, .self_ty = .poison });
        }
        // An erased closure's entry and release are bodies this compiler
        // generates for the callable type the call settled.
        if (decl == self.raw_accesses.closure_entry or decl == self.raw_accesses.closure_settle) {
            const recorded_args = normal.selection.own_args;
            const settled = try self.gpa.alloc(TypeId, recorded_args.len);
            defer self.gpa.free(settled);
            for (recorded_args, 0..) |arg, i| settled[i] = try self.through(arg);
            const body = self.raw_accesses.erasedBody(decl, settled).?;
            if (decl == self.raw_accesses.closure_entry)
                try self.internCalled(id, .{ .body = body, .args = &.{}, .self_ty = .poison })
            else
                _ = try self.reference(.{ .body = body, .args = &.{}, .self_ty = .poison });
            return;
        }
        if (self.raw_accesses.relayout(decl) != null) {
            try self.prepareArrayRelayout(normal);
            return;
        }
        if (decl == self.raw_accesses.put) try self.recordFixedABIArguments(normal);
        if (self.typing.lowers(decl) and !self.raw_accesses.selectsGpu(decl) and !self.raw_accesses.selectsScalarRecording(decl)) return;
        if (self.ast.declIsExtern(decl) or self.ast.declIsExport(decl)) try self.recordFixedABIArguments(normal);
        if (self.ast.declBody(decl) == ExprId.none and !self.ast.declIsExtern(decl)) return;
        const recorded = normal.selection.own_args;
        const args = try self.gpa.alloc(TypeId, recorded.len);
        defer self.gpa.free(args);
        for (recorded, 0..) |arg, i| args[i] = try self.through(arg);
        try self.internCalled(id, .{ .body = .{ .declaration = decl }, .args = args, .self_ty = held, .impl_args = impl_args });
    }

    /// Canonicalize the column types before sealing the concrete pool. The
    /// primitive's generic signature cannot establish the shape of its row.
    fn prepareArrayRelayout(self: *Discovery, call_row: types_mod.NormalizedCall) !void {
        const array_type = try self.through(self.typing.exprType(call_row.at));
        if (array_type == .never or array_type == .poison) return;
        if (!try self.pool.prepareColumnarArray(array_type)) {
            try self.sink.addError(.t_soa_layout, self.ast.fileOfExpr(call_row.at), self.ast.exprSpan(call_row.at), "array relayout requires an owned, copyable record with a representable column layout", "use a fixed array of owned, copyable records");
            return;
        }
        self.table.reaches_physical_result = true;
    }

    /// No predicate work exists for ordinary calls. Accepted generic arguments
    /// are composed through the caller before the shared scalar evaluation.
    fn checkConstantPreconditions(self: *Discovery, call_row: types_mod.NormalizedCall, declaration: DeclId) !void {
        var scope = (try preconditions.CallScope.init(self.gpa, self.ast, self.resolution, self.typing, self.pool, call_row, self.instance, typecheck.bodyParametersOf(self.ast, self.resolution, self.typing, declaration))) orelse return;
        defer scope.deinit(self.gpa);
        var evaluation: preconditions.Evaluation = .{
            .gpa = self.gpa,
            .ast = self.ast,
            .resolution = self.resolution,
            .typing = self.typing,
            .calls = self.calls,
            .pool = self.pool,
            .caller = self.instance,
            .call = call_row,
            .callee = scope.instance,
        };
        defer evaluation.deinit();
        for (self.ast.declPreconditions(scope.instance.decl)) |requirement| {
            const value = try evaluation.value(requirement.condition);
            if (value != .truth or value.truth) continue;
            try self.sink.addError(.t_precondition, self.ast.fileOfExpr(call_row.at), self.ast.exprSpan(call_row.at), "constant arguments do not satisfy the function's precondition", "this call makes a required predicate false");
            break;
        }
    }

    /// The body a call or a function value naming `named` reaches through
    /// what the checker recorded for its head: the member of an inherent
    /// implementation at a concrete receiver, or the implementing member a
    /// trait's operation selects. Null where no body is reached, which a
    /// missing implementation reports. A call to an operation the compiler
    /// provides is lowered as that operation; a function value reaching one
    /// has nothing to hold, and `value` reports it.
    fn implementedBody(self: *Discovery, named: DeclId, record: types_mod.CallImpl, at: ExprId, value: bool) std.mem.Allocator.Error!?SelectedMember {
        const receiver = try self.through(record.self_ty);
        if (!record.ofATrait()) {
            const head = try inherentHead(self.ast, self.typing, named, receiver, PoolArguments{ .pool = self.pool }) orelse return null;
            return .{ .body = .{ .declaration = named }, .self_ty = head.held, .impl_args = head.impl_args };
        }
        const args = try self.gpa.alloc(TypeId, record.args.len);
        defer self.gpa.free(args);
        for (record.args, 0..) |arg, i| args[i] = try self.through(arg);
        const choice = try self.pool.implementationChoice(DeclId.at(record.trait), args, receiver) orelse {
            try self.missingImplementation(DeclId.at(record.trait), args, receiver, at);
            return null;
        };
        const view = self.pool.view();
        const found = if (value) valueMember(self.ast, &view, choice, DeclId.at(record.trait), named) else selectedMember(self.ast, &view, choice, named);
        return found orelse {
            if (value) try reportBodilessOperation(self.sink, self.ast.fileOfExpr(at), self.ast.exprSpan(at), self.ast.tokenText(self.ast.declName(named)), view.nameOf(receiver));
            return null;
        };
    }

    fn missingImplementation(
        self: *Discovery,
        trait: DeclId,
        args: []const TypeId,
        held: TypeId,
        at: ExprId,
    ) std.mem.Allocator.Error!void {
        const sink = self.sink;
        try reportMissingImplementation(
            self.gpa,
            sink,
            self.ast,
            self.pool,
            trait,
            args,
            held,
            self.ast.fileOfExpr(at),
            self.ast.exprSpan(at),
            typecheck.missing_at_instantiation,
        );
    }

    /// The generated reporting call on one early edge out of a Result-returning
    /// entry point. Lowering emits it at each `?` and written `return`; the
    /// interner makes later edges lookups, but the first edge fixes its place
    /// in the ordered set.
    fn entryReport(self: *Discovery) std.mem.Allocator.Error!void {
        if (self.instance.decl != self.resolution.entry) return;
        const answer = try self.through(self.typing.declReturn(self.instance.decl));
        const view = self.pool.view();
        const bad = view.failureVariantOf(answer) orelse return;
        if (view.variantFieldCount(answer, bad) == 0) return;
        const held = view.variantFieldType(answer, bad, 0);
        if (held == .never) return;
        const report = EntryReporters.init(self.program).select(try self.pool.capabilityOf(held));
        if (report == DeclId.none) return;
        _ = try self.reference(.{ .body = .{ .declaration = report }, .args = &.{held}, .self_ty = .poison });
    }

    fn renderedInterpolation(self: *Discovery, id: ExprId, signature: DeclId) std.mem.Allocator.Error!bool {
        const normal = self.calls.callOf(self.typing, id) orelse return false;
        const record = normal.selection.implementation orelse return false;
        if (!record.ofATrait() or signature != (self.formatting.display.member orelse return false)) return false;

        const held = try self.through(record.self_ty);
        {
            const view = self.pool.view();
            if (!rendersDisplayItself(&view, self.formatting.display.trait, held, DeclId.at(record.trait))) return false;
        }

        const recorded = normal.selection.own_args;
        const settled = try self.gpa.alloc(TypeId, recorded.len);
        defer self.gpa.free(settled);
        for (recorded, 0..) |arg, i| settled[i] = try self.through(arg);

        try self.renderedPieces(held, settled, id);
        return true;
    }

    /// Discover what renders each piece of the interpolation `held` for a
    /// writer settled to `settled`. A piece that is itself an interpolation
    /// rendered through `Display` has no implementation to reach; its own
    /// pieces are discovered instead, so a literal may hold another one.
    /// The recursion is as deep as the literals are nested in source.
    fn renderedPieces(self: *Discovery, held: TypeId, settled: []const TypeId, id: ExprId) std.mem.Allocator.Error!void {
        const pieces = self.pool.view().fieldCount(held);
        var i: u32 = 0;
        while (i < pieces) : (i += 1) {
            const piece = self.pool.view().interpolationValue(held, i);
            if (i % 2 == 1) {
                const format = self.pool.interpolationFormats(held)[i / 2];
                if (format.laysOut()) {
                    const layout = self.layouts.of(format, self.pool.view().layoutShape(DeclId.none, piece), piece);
                    if (layout.decl == DeclId.none) continue;
                    const args = try layout.arguments(self.gpa, piece, settled);
                    defer self.gpa.free(args);
                    _ = try self.reference(.{ .body = .{ .declaration = layout.decl }, .args = args, .self_ty = .poison });
                    continue;
                }
            }
            const target = if (i % 2 == 0)
                self.formatting.display
            else
                self.formatting.target(self.pool.interpolationFormats(held)[i / 2]);
            const trait = target.trait orelse continue;
            const signature_for_piece = target.member orelse continue;
            {
                const view = self.pool.view();
                if (rendersDisplayItself(&view, self.formatting.display.trait, piece, trait)) {
                    try self.renderedPieces(piece, settled, id);
                    continue;
                }
            }
            const row = try self.pool.implementationRow(trait, &.{}, piece) orelse {
                try self.missingImplementation(trait, &.{}, piece, id);
                continue;
            };
            const implementation = row.decl;
            const member = self.typing.supply_index.memberOf(implementation, signature_for_piece) orelse continue;
            const choice = self.pool.implementation_selections.choiceOf(trait, &.{}, piece).?;
            const receiver = receiverKeying(self.ast, implementation, choice.receiver);
            _ = try self.reference(.{ .body = .{ .declaration = member }, .args = settled, .self_ty = receiver, .impl_args = choice.impl_args });
        }
    }

    const Implemented = struct {
        row: types_mod.Implementation,
        member: DeclId,
        held: TypeId,
        impl_args: []const TypeId,
    };

    fn implemented(
        self: *Discovery,
        trait: ?DeclId,
        member: ?DeclId,
        args: []const TypeId,
        held: TypeId,
        at: ExprId,
    ) std.mem.Allocator.Error!?Implemented {
        const declared = trait orelse return null;
        const signature = member orelse return null;
        const row = try self.pool.implementationRow(declared, args, held) orelse {
            try self.missingImplementation(declared, args, held, at);
            return null;
        };
        if (row.isAmbient()) return null;
        const choice = self.pool.implementation_selections.choiceOf(declared, args, held).?;
        return .{
            .row = row,
            .member = self.typing.supply_index.memberOf(row.decl, signature) orelse return null,
            .held = receiverKeying(self.ast, row.decl, choice.receiver),
            .impl_args = choice.impl_args,
        };
    }

    /// The `From` implementation a converting `?` calls in this instance.
    fn errorConversion(self: *Discovery, conversion: types_mod.TryConversion, at: ExprId) std.mem.Allocator.Error!void {
        const source = try self.through(conversion.source);
        const target = try self.through(conversion.target);
        if (try self.implemented(conversion.trait, conversion.member, &.{source}, target, at)) |found|
            try self.internImplemented(found);
    }

    fn internImplemented(self: *Discovery, found: Implemented) std.mem.Allocator.Error!void {
        _ = try self.reference(.{ .body = .{ .declaration = found.member }, .args = &.{}, .self_ty = found.held, .impl_args = found.impl_args });
    }

    fn comparison(self: *Discovery, id: ExprId, tag: node.Expr.Tag, lhs: ExprId) std.mem.Allocator.Error!void {
        const operand = try self.through(self.typing.exprType(lhs));
        const equality = equatableDecl(self.ast, self.resolution);
        const comparable = comparableDecl(self.ast, self.resolution);
        const equals = traitMemberNamed(self.ast, self.resolution, equality, "equals");
        const less = traitMemberNamed(self.ast, self.resolution, comparable, "less");

        if (tag != .eq and tag != .ne) {
            if (try self.implemented(comparable, less, &.{}, operand, id)) |found|
                try self.comparisonTarget(id, .less, comparable.?, operand, found);
        }
        if (tag != .lt and tag != .gt) {
            if (try self.implemented(equality, equals, &.{}, operand, id)) |found|
                try self.comparisonTarget(id, .equals, equality.?, operand, found);
        }
    }

    fn comparisonTarget(self: *Discovery, expression: ExprId, role: ProtocolRole, trait: DeclId, operand: TypeId, found: Implemented) !void {
        if (columnarRowType(self.pool.view(), operand) == null) return self.internImplemented(found);
        if (self.ast.declIsExtern(found.member) or self.ast.declIsExport(found.member)) {
            const pair = self.ast.binary(expression);
            const storage: types_mod.StorageType = .{ .ty = operand, .array = .ordinary };
            try self.requireArrayStorage(pair.lhs, storage, .callable_abi);
            try self.requireArrayStorage(pair.rhs, storage, .callable_abi);
            return self.internImplemented(found);
        }
        const target = try self.table.intern(.{
            .body = .{ .declaration = found.member },
            .args = &.{},
            .self_ty = found.held,
            .impl_args = found.impl_args,
        }, self.program, self.pool);
        const facts = self.table.representation_facts.get(self.owner).?;
        try facts.protocol_calls.put(self.gpa, .{ .expression = expression, .role = role }, .{
            .callee = target.id,
            .trait = trait,
            .receiver = operand,
            .answers = .bool_,
        });
    }

    fn walkFor(self: *Discovery, id: ExprId, tag: node.Expr.Tag, head: ExprId) std.mem.Allocator.Error!void {
        const walked = try self.through(self.typing.exprType(head));
        try self.expr(head);
        const slice_sequence = self.table.has_growable_construction and slice: {
            const collection = self.pool.view().collectionOf(walked) orelse break :slice false;
            break :slice collection.kind == .slice;
        };
        if (tag != .for_ or slice_sequence)
            try self.requireArrayStorage(head, .{ .ty = walked, .array = .ordinary }, .row_walk);

        switch (self.pool.view().get(walked)) {
            // A walk whose head diverges never asks what it yields.
            .array, .never => return,
            else => {},
        }

        const iterator = iteratorDecl(self.ast, self.resolution);
        const next = traitMemberNamed(self.ast, self.resolution, iterator, "next");
        // `for x in &it` advances the iterator itself, so only its `next` is
        // reached.
        if (tag == .for_ and self.ast.exprTag(head) == .marked) {
            if (try self.implemented(iterator, next, &.{}, walked, id)) |steps| {
                const target = try self.table.intern(.{ .body = .{ .declaration = steps.member }, .args = &.{}, .self_ty = steps.held, .impl_args = steps.impl_args }, self.program, self.pool);
                const facts = self.table.representation_facts.get(self.owner).?;
                const answers = try self.pool.settledBy(steps.row, next.?, steps.impl_args) orelse return;
                try facts.protocol_calls.put(self.gpa, .{ .expression = head, .role = .next }, .{ .callee = target.id, .trait = iterator.?, .receiver = walked, .answers = answers });
            }
            return;
        }
        if (tag == .for_) {
            const sequence = sequenceDecl(self.ast, self.resolution);
            const iterate = traitMemberNamed(self.ast, self.resolution, sequence, "iterate");
            const begins = (try self.implemented(sequence, iterate, &.{}, walked, id)) orelse return;
            try self.internImplemented(begins);
            const positions = try self.pool.settledBy(begins.row, iterate orelse return, begins.impl_args) orelse return;
            if (try self.implemented(iterator, next, &.{}, positions, id)) |steps|
                try self.internImplemented(steps);
            return;
        }

        const plan = self.calls.traversalPlan(self.typing, id) orelse return;
        const traversal = plan.decl;
        const recorded = plan.impl_args;
        const bound = try self.gpa.alloc(TypeId, recorded.len);
        defer self.gpa.free(bound);
        for (recorded, bound) |written, *settled| settled.* = try self.through(written);
        const member_instance = try typecheck.bodyParametersOf(self.ast, self.resolution, self.typing, traversal).splicedAt(self.gpa, traversal, walked, bound);
        defer self.gpa.free(member_instance.args);

        const positions = position: {
            const saved = self.instance;
            self.instance = member_instance;
            defer self.instance = saved;
            switch (plan.positions) {
                .expression => |init| {
                    const ty = try self.through(self.typing.exprType(init));
                    try self.expr(init);
                    break :position ty;
                },
                .array => |array| break :position try self.through(array.iterator),
            }
        };

        if (positions != .poison) {
            if (try self.implemented(iterator, next, &.{}, positions, id)) |steps|
                try self.internImplemented(steps);
        }

        if (self.calls.projectionOf(self.typing, id)) |found| {
            try self.splicedPath(found, ExprId.none, ExprId.none, walked);
        }
    }
};

/// Producer-owned request topology and logical call sites. Shared summaries
/// settle before root-reachable concrete contexts are materialized.
const RequestFlow = struct {
    const FactId = RepresentationFacts.FactId;
    const Writeback = struct { parameter: u32, destination: FactId };
    const KeptReceipt = struct { caller: InstanceId, callback: FactId, address: FactId, address_parameter: u8 };
    /// A dependency on one accepted call's argument substitution. Unlike a
    /// lexical parameter, equal logical types at other calls do not share it.
    const CallTypeInputKey = struct {
        caller: InstanceId,
        logical: InstanceId,
        expression: ExprId,
        placement: ?@import("../ownership/cfg.zig").Placement,
        parameter: RepresentationFacts.TypeParameterKey,
    };
    const Call = struct {
        caller: InstanceId,
        site: union(enum) { source: ExprId, address: ExprId, generated: enum { erased_closure } },
        placement: ?@import("../ownership/cfg.zig").Placement = null,
        logical: InstanceId,
        /// Source value bindings and an optional tagged analysis-only body
        /// environment. Lowering reads accepted syntax operands, never this.
        arguments: []FactId,
        result: ?FactId,
        closed_environment: ?FactId = null,
        creator_result: ?FactId = null,
        kept_output: ?FactId = null,
        kept_input: bool = false,
        kept_bound: bool = false,
        writebacks: []Writeback,
        type_arguments: std.AutoHashMapUnmanaged(RepresentationFacts.TypeParameterKey, FactId) = .empty,
        schema_arguments: std.AutoHashMapUnmanaged(RepresentationFacts.SchemaInputId, FactId) = .empty,
        protocol: ?struct { role: ProtocolRole, trait: DeclId, receiver: TypeId, answers: TypeId } = null,
        fn sourceExpression(self: @This()) ?ExprId {
            return switch (self.site) {
                .source, .address => |expression| expression,
                .generated => null,
            };
        }
    };

    gpa: std.mem.Allocator,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    disposals: *const DisposalPlan,
    sink: *Sink,
    out: *Instantiation,
    participating_bodies: ?[]const bool = null,
    shape_body: InstanceId = .none,
    unrequested_fact: ?FactId = null,
    logical_origins: std.AutoHashMapUnmanaged(InstanceId, InstanceId) = .empty,
    values: RequestValues = .{},
    views: RequestViewGraph = .{},
    view_owner: InstanceId = .none,
    view_bodies: std.AutoHashMapUnmanaged(InstanceId, void) = .empty,
    view_site: ?struct { expression: ExprId, site: @import("../ownership/cfg.zig").ValueFlow.ValueSite } = null,
    type_uses: RequestTypeUses = .{},
    type_demands: std.ArrayList(TypeDemand) = .empty,
    call_type_inputs: std.AutoHashMapUnmanaged(CallTypeInputKey, RequestValues.ValueId) = .empty,
    calls: std.ArrayList(Call) = .empty,
    kept_receipts: std.ArrayList(KeptReceipt) = .empty,
    receipt_allocator: ReceiptAllocator = if (@import("builtin").is_test) null else {},
    schema_steps: if (@import("builtin").is_test) usize else void = if (@import("builtin").is_test) 0 else {},
    schema_source_edges: if (@import("builtin").is_test) usize else void = if (@import("builtin").is_test) 0 else {},
    schema_paths: std.ArrayList(SchemaPath) = .empty,
    schema_path_index: std.AutoHashMapUnmanaged(SchemaPath, SchemaPathId) = .empty,
    schema_sources: std.AutoHashMapUnmanaged(SchemaKey, std.ArrayList(SchemaSource)) = .empty,
    schema_formals: std.AutoHashMapUnmanaged(InstanceId, std.ArrayList(SchemaFormal)) = .empty,
    legacy_schema_indexed: std.AutoHashMapUnmanaged(InstanceId, void) = .empty,
    runtime_incoming: ?[]usize = null,
    runtime_incoming_calls: usize = 0,
    schema_answers: std.AutoHashMapUnmanaged(SchemaQuery, SchemaAnswer) = .empty,
    schema_nodes: std.ArrayList(SchemaNode) = .empty,
    schema_outputs: std.AutoHashMapUnmanaged(SchemaNodeId, SchemaOutputs) = .empty,
    schema_false: ?SchemaNodeId = null,
    schema_formal_index: std.AutoHashMapUnmanaged(SchemaFormalKey, SchemaFormal) = .empty,
    schema_input_questions: std.AutoHashMapUnmanaged(RequestSchemaInputs.QuestionId, SchemaInputQuestion) = .empty,
    schema_input_pending: std.ArrayList(RequestSchemaInputs.QuestionId) = .empty,
    schema_input_cursor: usize = 0,
    const SchemaFormalKey = struct { owner: InstanceId, input: u32 };
    const SchemaInputQuestion = struct { source: SchemaSourceQuery, node: SchemaNodeId };
    const TypeDemand = struct { owner: InstanceId, parameter: RepresentationFacts.TypeParameterKey };
    const SchemaPathId = enum(u32) { root = 0, _ };
    const SchemaPath = struct { parent: SchemaPathId, step: ComponentProjection };
    const SchemaSource = struct { input: u32, path: SchemaPathId, arguments_only: bool };
    const SchemaKey = struct { owner: InstanceId, parameter: RepresentationFacts.TypeParameterKey };

    const SchemaFormal = struct { input: u32, root: RequestValues.ValueId, pattern: RequestPatterns.Id };
    const SchemaSourceQuery = struct { view: RequestViewGraph.Id, pattern: RequestPatterns.Id, formal: SchemaFormalKey, schema: bool = false };
    const SchemaSeedQuery = struct { formal: RequestPatterns.Id, ty: TypeId, supplied: RequestValues.Seed, schema: bool = false };
    const SchemaQuery = union(enum) { source: SchemaSourceQuery, seed: SchemaSeedQuery };
    const SchemaNodeId = enum(u32) { _ };
    const SchemaLeaf = struct { parameter: RepresentationFacts.TypeParameterKey, value: RequestValues.ValueId, arguments_only: bool };
    const SchemaNode = struct { leaf: ?SchemaLeaf = null, children: []const SchemaNodeId = &.{} };
    const SchemaOutputs = std.AutoHashMapUnmanaged(RepresentationFacts.TypeParameterKey, RequestValues.ValueId);
    const SchemaAnswer = union(enum) { pending, unsupported, known: SchemaNodeId };
    const SchemaResult = union(enum) { unsupported, absent, known: RequestValues.ValueId };
    const SchemaFrame = struct {
        query: SchemaQuery,
        entered: bool = false,
        direct: ?SchemaAnswer = null,
        dependencies: std.ArrayList(SchemaQuery) = .empty,
        answers: std.ArrayList(SchemaNodeId) = .empty,
        cursor: usize = 0,
        fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
            self.dependencies.deinit(gpa);
            self.answers.deinit(gpa);
        }
    };

    fn addSchemaNode(self: *RequestFlow, node_: SchemaNode) !SchemaNodeId {
        const id: SchemaNodeId = @enumFromInt(std.math.cast(u32, self.schema_nodes.items.len) orelse return error.OutOfMemory);
        try self.schema_nodes.append(self.gpa, node_);
        return id;
    }

    fn schemaFalse(self: *RequestFlow) !SchemaNodeId {
        if (self.schema_false) |known| return known;
        const result = try self.addSchemaNode(.{});
        self.schema_false = result;
        return result;
    }

    fn noteSchemaFormal(self: *RequestFlow, owner: InstanceId, formal: SchemaFormal) !void {
        const indexed = try self.schema_formal_index.getOrPut(self.gpa, .{ .owner = owner, .input = formal.input });
        if (indexed.found_existing) {
            std.debug.assert(std.meta.eql(indexed.value_ptr.*, formal));
            return;
        }
        indexed.value_ptr.* = formal;
        const slot = try self.schema_formals.getOrPut(self.gpa, owner);
        if (!slot.found_existing) slot.value_ptr.* = .empty;
        try slot.value_ptr.append(self.gpa, formal);
    }

    fn ensureLegacySchema(self: *RequestFlow, owner: InstanceId) !void {
        if (self.legacy_schema_indexed.contains(owner)) return;
        if (self.schema_formals.get(owner)) |roots| for (roots.items) |root|
            try self.values.legacyIndexFormalSchema(self, root.root, root.pattern, owner, root.input);
        try self.legacy_schema_indexed.put(self.gpa, owner, {});
    }

    /// A narrow, exact schema equation over immutable accepted TypeUse seeds.
    /// Unsupported origins retain the existing route; they are never ordinary.
    fn prepareSchema(self: *RequestFlow, frame: *SchemaFrame) !void {
        switch (frame.query) {
            .source => |query| {
                if (query.pattern == .ordinary) {
                    frame.direct = .{ .known = try self.schemaFalse() };
                    return;
                }
                const view = self.views.nodes.get(query.view.index());
                switch (view.kind) {
                    .unknown, .unsupported, .selected => {
                        frame.direct = .unsupported;
                        return;
                    },
                    .input => if (self.runtime_incoming == null or view.owner.index() >= self.runtime_incoming.?.len or self.runtime_incoming.?[view.owner.index()] != 0) {
                        const question = try self.schemaInputNode(query);
                        if (question != .known) {
                            frame.direct = .unsupported;
                            return;
                        }
                        // The input relation and its written declaration seed
                        // are distinct. Explicit written requests still apply.
                        try frame.answers.append(self.gpa, question.known);
                    },
                    .product, .range => if (view.seeds.items.len == 0) {
                        frame.direct = .unsupported;
                        return;
                    },
                    .forward, .borrowed => if (view.seeds.items.len == 0 and view.sources.items.len == 0 and view.parent == null) {
                        frame.direct = .unsupported;
                        return;
                    },
                    .ordinary => {},
                }
                for (view.seeds.items) |seed| try frame.dependencies.append(self.gpa, .{ .seed = .{
                    .formal = query.pattern,
                    .ty = RequestValues.ordinaryType(self, view.ty),
                    .supplied = seed,
                    .schema = query.schema,
                } });
                if (view.kind == .forward or view.kind == .borrowed) {
                    for (view.sources.items) |source| try frame.dependencies.append(self.gpa, .{ .source = .{
                        .view = source,
                        .formal = query.formal,
                        .pattern = query.pattern,
                        .schema = query.schema,
                    } });
                    if (view.kind == .borrowed) if (view.parent) |parent| try frame.dependencies.append(self.gpa, .{ .source = .{
                        .view = parent,
                        .formal = query.formal,
                        .pattern = query.pattern,
                        .schema = query.schema,
                    } });
                }
            },
            .seed => |query| {
                if (query.formal == .ordinary or query.supplied.pattern == .ordinary) {
                    frame.direct = .{ .known = try self.schemaFalse() };
                    return;
                }
                const patterns = &self.type_uses.patterns;
                const ordinal = @intFromEnum(query.formal) - 1;
                switch (patterns.nodes.items(.kind)[ordinal]) {
                    .parameter => {
                        const parameter = patterns.nodes.items(.parameter_key)[ordinal];
                        const ty = self.out.pool.get(query.ty);
                        const array = ty == .array;
                        const nominal = ty == .struct_ or ty == .enum_;
                        const closure = ty == .closure;
                        // Exactly the existing formal-schema eligibility:
                        // ordinary runtime array-root requests do not become
                        // lexical type requests. Nominal/closure arguments
                        // remain distinct from runtime fields and captures.
                        if ((!query.schema or !array) and !nominal and !closure) {
                            frame.direct = .{ .known = try self.schemaFalse() };
                            return;
                        }
                        const value = try self.values.add(self, query.ty, false);
                        try self.values.seedAt(self, value, query.supplied.pattern, query.supplied.context, query.supplied.kind);
                        frame.direct = .{ .known = try self.addSchemaNode(.{ .leaf = .{ .parameter = parameter, .value = value, .arguments_only = !(query.schema and array) } }) };
                    },
                    .joined => {
                        const arguments = patterns.nodes.items(.arguments)[ordinal];
                        for (arguments) |argument| try frame.dependencies.append(self.gpa, .{ .seed = .{
                            .formal = argument,
                            .ty = query.ty,
                            .supplied = query.supplied,
                            .schema = query.schema,
                        } });
                    },
                    .nominal => {
                        const arguments = patterns.nodes.items(.arguments)[ordinal];
                        for (arguments, 0..) |argument, index| {
                            if (argument == .ordinary) continue;
                            const step: ComponentProjection = .{ .type_argument = @intCast(index) };
                            const child_ty = RequestProfileSeeds.childType(self, query.ty, step) orelse {
                                frame.direct = .unsupported;
                                return;
                            };
                            const child = try RequestValues.childPattern(self, query.ty, query.supplied, step) orelse {
                                frame.direct = .unsupported;
                                return;
                            };
                            try frame.dependencies.append(self.gpa, .{ .seed = .{
                                .formal = argument,
                                .ty = RequestValues.ordinaryType(self, child_ty),
                                .supplied = .{ .pattern = child, .context = query.supplied.context, .kind = query.supplied.kind },
                                .schema = true,
                            } });
                        }
                    },
                    .callable, .call_input, .creator_result => frame.direct = .unsupported,
                    // Same eligibility as the retained formal-schema route.
                    .array, .projection, .admission => frame.direct = .{ .known = try self.schemaFalse() },
                }
            },
        }
    }

    /// A symbolic per-input equation. Gathering labels traverses accepted
    /// pattern/type DAG states; it never enumerates selector paths or answers
    /// qualification from an erased type. Incoming calls bind its ports later.
    fn schemaInputNode(self: *RequestFlow, query: SchemaSourceQuery) !SchemaAnswer {
        const view = self.views.nodes.get(query.view.index());
        std.debug.assert(view.kind == .input);
        const formal = self.schema_formal_index.get(query.formal) orelse
            @panic("compiler defect: schema input has no accepted formal anchor");
        std.debug.assert(formal.pattern == query.pattern);
        const State = struct { pattern: RequestPatterns.Id, ty: TypeId, schema: bool };
        const Leaf = struct { parameter: RepresentationFacts.TypeParameterKey, ty: TypeId, arguments_only: bool };
        var pending: std.ArrayList(State) = .empty;
        defer pending.deinit(self.gpa);
        var seen: std.AutoHashMapUnmanaged(State, void) = .empty;
        defer seen.deinit(self.gpa);
        var leaves: std.AutoHashMapUnmanaged(RepresentationFacts.TypeParameterKey, Leaf) = .empty;
        defer leaves.deinit(self.gpa);
        try pending.append(self.gpa, .{ .pattern = query.pattern, .ty = RequestValues.ordinaryType(self, view.ty), .schema = query.schema });
        while (pending.pop()) |state| {
            if (state.pattern == .ordinary) continue;
            if ((try seen.getOrPut(self.gpa, state)).found_existing) continue;
            if (@import("builtin").is_test) self.schema_steps += 1;
            const patterns = &self.type_uses.patterns;
            const ordinal = @intFromEnum(state.pattern) - 1;
            switch (patterns.nodes.items(.kind)[ordinal]) {
                .parameter => {
                    const tag = self.out.pool.get(state.ty);
                    const array = tag == .array;
                    const nominal = tag == .struct_ or tag == .enum_;
                    const closure = tag == .closure;
                    if ((!state.schema or !array) and !nominal and !closure) continue;
                    const parameter = patterns.nodes.items(.parameter_key)[ordinal];
                    const leaf: Leaf = .{ .parameter = parameter, .ty = state.ty, .arguments_only = !(state.schema and array) };
                    const entry = try leaves.getOrPut(self.gpa, parameter);
                    if (entry.found_existing) std.debug.assert(std.meta.eql(entry.value_ptr.*, leaf)) else entry.value_ptr.* = leaf;
                },
                .nominal, .joined => {
                    const nominal = patterns.nodes.items(.kind)[ordinal] == .nominal;
                    const arguments = patterns.nodes.items(.arguments)[ordinal];
                    if (@import("builtin").is_test) self.schema_steps += arguments.len;
                    for (arguments, 0..) |argument, index| {
                        if (argument == .ordinary) continue;
                        const child = if (nominal) RequestProfileSeeds.childType(self, state.ty, .{ .type_argument = @intCast(index) }) orelse return .unsupported else state.ty;
                        try pending.append(self.gpa, .{ .pattern = argument, .ty = RequestValues.ordinaryType(self, child), .schema = state.schema or nominal });
                    }
                },
                .callable, .call_input, .creator_result => return .unsupported,
                // Exactly the existing accepted formal-schema eligibility.
                .array, .projection, .admission => {},
            }
        }
        if (leaves.count() == 0) return .{ .known = try self.schemaFalse() };
        const registry = &self.out.builder.schema_inputs;
        const owner = try registry.internContext(self.gpa, self.out.builder.instances.items[view.owner.index()].key);
        const formal_context = try registry.internContext(self.gpa, self.out.builder.instances.items[query.formal.owner.index()].key);
        const id = try registry.internQuestion(self.gpa, .{ .owner = owner, .input = view.parameter, .formal = formal_context, .formal_input = query.formal.input, .schema = query.schema });
        if (self.schema_input_questions.get(id)) |known| return .{ .known = known.node };
        const node_id = try self.addSchemaNode(.{});
        try self.schema_input_questions.put(self.gpa, id, .{ .source = query, .node = node_id });
        // The cell exists before incoming-call exploration, including a
        // recursive call that asks for this exact input equation again.
        try self.schema_input_pending.append(self.gpa, id);
        const ordered = try self.gpa.alloc(Leaf, leaves.count());
        defer self.gpa.free(ordered);
        var rows = leaves.valueIterator();
        var count: usize = 0;
        while (rows.next()) |leaf| : (count += 1) ordered[count] = leaf.*;
        std.mem.sort(Leaf, ordered, {}, struct {
            fn less(_: void, left: Leaf, right: Leaf) bool {
                return typeRequestLess({}, .{ .parameter = left.parameter, .path = &.{} }, .{ .parameter = right.parameter, .path = &.{} });
            }
        }.less);
        const children = try self.gpa.alloc(SchemaNodeId, ordered.len);
        errdefer self.gpa.free(children);
        for (ordered, children) |leaf, *child| {
            const port = try registry.internPort(self.gpa, id, leaf.parameter, leaf.ty, leaf.arguments_only);
            const value = try self.values.add(self, leaf.ty, false);
            try self.out.builder.representation_facts.get(view.owner).?.schema_inputs.put(self.gpa, port, self.values.rootFact(value));
            child.* = try self.addSchemaNode(.{ .leaf = .{ .parameter = leaf.parameter, .value = value, .arguments_only = leaf.arguments_only } });
        }
        self.schema_nodes.items[@intFromEnum(node_id)].children = children;
        return .{ .known = node_id };
    }

    fn legacySchemaInput(self: *RequestFlow, question: SchemaInputQuestion, actual: RequestValues.ValueId, parameter: RepresentationFacts.TypeParameterKey, destination: RequestValues.ValueId) !void {
        try self.ensureLegacySchema(question.source.formal.owner);
        const sources = self.schema_sources.get(.{ .owner = question.source.formal.owner, .parameter = parameter }) orelse return;
        var path: std.ArrayList(ComponentProjection) = .empty;
        defer path.deinit(self.gpa);
        for (sources.items) |source| {
            if (source.input != question.source.formal.input) continue;
            if (@import("builtin").is_test) self.schema_steps += 1;
            path.clearRetainingCapacity();
            var selector = source.path;
            while (selector != .root) {
                if (@import("builtin").is_test) self.schema_steps += 1;
                const part = self.schema_paths.items[@intFromEnum(selector) - 1];
                try path.append(self.gpa, part.step);
                selector = part.parent;
            }
            var value = actual;
            var left = path.items.len;
            while (left != 0) {
                left -= 1;
                value = try self.values.project(self, value, path.items[left]);
            }
            if (source.arguments_only)
                try self.values.linkKind(self, value, destination, false, null, .type_arguments)
            else
                try self.values.transport(self, value, destination);
        }
    }

    fn closeSchemaInput(self: *RequestFlow, id: RequestSchemaInputs.QuestionId, incoming: []const std.ArrayList(usize)) !void {
        const question = self.schema_input_questions.get(id).?;
        const view = self.views.nodes.get(question.source.view.index());
        if (self.outsideRequestSources(view.owner)) return;
        // schemaInputNode registers the cell, fills its ports without any
        // recursive schemaQuery, then returns before this pending work runs.
        // Existing cells return their cached node before the port producer.
        // A query here may append NEW questions and relocate Question structs,
        // but cannot append to this separately owned, completed ports buffer.
        const ports = self.out.builder.schema_inputs.questions.items[id.index()].ports.items;
        for (incoming[view.owner.index()].items) |call_index| {
            const call = &self.calls.items[call_index];
            if (self.outsideRequestSources(call.caller)) continue;
            std.debug.assert(view.parameter < call.arguments.len);
            const actual_fact = call.arguments[view.parameter];
            const actual = self.values.by_fact.get(actual_fact).?;
            for (ports) |port_id| {
                // Reacquire each record: the source query can intern another
                // input equation and grow the global descriptor buffers.
                const port = self.out.builder.schema_inputs.ports.items[port_id.index()];
                if (@import("builtin").is_test) self.schema_steps += 1;
                const value = try self.values.add(self, port.ty, false);
                const answer = if (self.views.by_fact.get(actual_fact)) |source|
                    try self.schemaQuery(.{ .source = .{ .view = source, .pattern = question.source.pattern, .formal = question.source.formal, .schema = question.source.schema } }, port.key.parameter)
                else
                    SchemaResult.unsupported;
                switch (answer) {
                    .known => |known| try self.values.transport(self, known, value),
                    .absent => {},
                    .unsupported => try self.legacySchemaInput(question, actual, port.key.parameter, value),
                }
                try call.schema_arguments.put(self.gpa, port_id, self.values.rootFact(value));
                const formal_fact = self.out.builder.representation_facts.get(view.owner).?.schema_inputs.get(port_id).?;
                const formal = self.values.by_fact.get(formal_fact).?;
                try self.values.linkShape(self, value, formal, if (port.arguments_only) .type_arguments else .all);
            }
        }
    }

    fn schemaEquation(self: *RequestFlow, root: SchemaQuery) !SchemaAnswer {
        std.debug.assert(self.views.sealed);
        if (self.schema_answers.get(root)) |known| return if (known == .pending) .unsupported else known;
        var frames: std.ArrayList(SchemaFrame) = .empty;
        defer {
            for (frames.items) |*frame| frame.deinit(self.gpa);
            frames.deinit(self.gpa);
        }
        try frames.append(self.gpa, .{ .query = root });
        while (frames.items.len != 0) {
            const top = frames.items.len - 1;
            if (!frames.items[top].entered) {
                frames.items[top].entered = true;
                if (self.schema_answers.get(frames.items[top].query)) |answer|
                    frames.items[top].direct = if (answer == .pending) .unsupported else answer
                else {
                    try self.schema_answers.put(self.gpa, frames.items[top].query, .pending);
                    if (@import("builtin").is_test) self.schema_steps += 1;
                    try self.prepareSchema(&frames.items[top]);
                    if (@import("builtin").is_test) self.schema_steps += frames.items[top].dependencies.items.len;
                }
            }
            if (frames.items[top].direct == null and frames.items[top].cursor < frames.items[top].dependencies.items.len) {
                const dependency = frames.items[top].dependencies.items[frames.items[top].cursor];
                if (self.schema_answers.get(dependency)) |answer| {
                    if (answer == .known) try frames.items[top].answers.append(self.gpa, answer.known) else frames.items[top].direct = .unsupported;
                    frames.items[top].cursor += 1;
                } else try frames.append(self.gpa, .{ .query = dependency });
                continue;
            }
            const answer = frames.items[top].direct orelse combine: {
                const children = try frames.items[top].answers.toOwnedSlice(self.gpa);
                errdefer self.gpa.free(children);
                break :combine SchemaAnswer{ .known = try self.addSchemaNode(.{ .children = children }) };
            };
            // Entry ownership was established before following dependencies.
            // Publishing the answer cannot allocate or grow this map.
            self.schema_answers.getPtr(frames.items[top].query).?.* = answer;
            var finished = frames.pop().?;
            finished.deinit(self.gpa);
        }
        return self.schema_answers.get(root).?;
    }

    /// Equation identity does not contain the demanded destination. One root
    /// closure indexes its shared reachable leaves once; repeated output
    /// queries then read the index. This is not a flattened path map at each
    /// equation node. Its cost is the reached nodes/edges and leaf rows per
    /// distinct queried root, in addition to the shared equation construction.
    fn schemaQuery(self: *RequestFlow, query: SchemaQuery, target: RepresentationFacts.TypeParameterKey) !SchemaResult {
        const equation = try self.schemaEquation(query);
        if (equation != .known) return .unsupported;
        const root = equation.known;
        if (!self.schema_outputs.contains(root)) {
            var outputs: SchemaOutputs = .empty;
            errdefer outputs.deinit(self.gpa);
            var visited: std.AutoHashMapUnmanaged(SchemaNodeId, void) = .empty;
            defer visited.deinit(self.gpa);
            var pending: std.ArrayList(SchemaNodeId) = .empty;
            defer pending.deinit(self.gpa);
            try pending.append(self.gpa, root);
            while (pending.pop()) |at| {
                const found = try visited.getOrPut(self.gpa, at);
                if (found.found_existing) continue;
                if (@import("builtin").is_test) self.schema_steps += 1;
                const item = self.schema_nodes.items[@intFromEnum(at)];
                if (item.leaf) |leaf| {
                    const entry = try outputs.getOrPut(self.gpa, leaf.parameter);
                    if (!entry.found_existing) entry.value_ptr.* = try self.values.add(self, self.values.typeOf(leaf.value), false);
                    // Accepted generic inference already established this
                    // parameter's logical type. Only request metadata joins.
                    std.debug.assert(self.values.typeOf(entry.value_ptr.*) == self.values.typeOf(leaf.value));
                    if (leaf.arguments_only)
                        try self.values.linkKind(self, leaf.value, entry.value_ptr.*, false, null, .type_arguments)
                    else
                        try self.values.transport(self, leaf.value, entry.value_ptr.*);
                }
                if (@import("builtin").is_test) self.schema_steps += item.children.len;
                try pending.appendSlice(self.gpa, item.children);
            }
            try self.schema_outputs.put(self.gpa, root, outputs);
        }
        // Absence is closed only after every reachable equation completed.
        const output = self.schema_outputs.get(root).?.get(target) orelse return .absent;
        return .{ .known = output };
    }

    fn seedKnownConstructionSchema(self: *RequestFlow, call: Call, parameter: RepresentationFacts.TypeParameterKey, actual: RequestValues.ValueId) !bool {
        switch (self.out.pool.get(self.values.typeOf(actual))) {
            .array, .struct_, .enum_, .closure => {},
            else => return false,
        }
        const roots = self.schema_formals.get(call.logical) orelse return true;
        var answers: std.ArrayList(RequestValues.ValueId) = .empty;
        defer answers.deinit(self.gpa);
        for (roots.items) |root| {
            if (root.input >= call.arguments.len) continue;
            const source = self.views.by_fact.get(call.arguments[root.input]) orelse return false;
            const answer = try self.schemaQuery(.{ .source = .{ .view = source, .pattern = root.pattern, .formal = .{ .owner = call.logical, .input = root.input } } }, parameter);
            switch (answer) {
                .unsupported => return false,
                .absent => {},
                .known => |value| try answers.append(self.gpa, value),
            }
        }
        // Preserve the complete subtree, including independent element and
        // nominal type-argument requests. A scalar root bit is insufficient.
        for (answers.items) |answer| try self.values.transport(self, answer, actual);
        return true;
    }

    fn schemaStep(self: *RequestFlow, parent: SchemaPathId, step: ComponentProjection) !SchemaPathId {
        const key: SchemaPath = .{ .parent = parent, .step = step };
        const entry = try self.schema_path_index.getOrPut(self.gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.schema_path_index.remove(key);
        const id: SchemaPathId = @enumFromInt(std.math.cast(u32, self.schema_paths.items.len + 1) orelse return error.OutOfMemory);
        try self.schema_paths.append(self.gpa, key);
        entry.value_ptr.* = id;
        return id;
    }

    fn noteSchemaSource(self: *RequestFlow, owner: InstanceId, parameter: RepresentationFacts.TypeParameterKey, source: SchemaSource) !void {
        const entry = try self.schema_sources.getOrPut(self.gpa, .{ .owner = owner, .parameter = parameter });
        if (!entry.found_existing) entry.value_ptr.* = .empty;
        try entry.value_ptr.append(self.gpa, source);
        if (@import("builtin").is_test) self.schema_source_edges += 1;
    }

    /// Read only the pre-indexed accepted formal paths for this demanded
    /// lexical slot. No type matching or runtime array-root inference occurs.
    fn seedInferredConstruction(self: *RequestFlow, call: Call, parameter: RepresentationFacts.TypeParameterKey, actual: RequestValues.ValueId) !void {
        if (parameter.kind != .construction) return;
        var lexical = parameter;
        lexical.kind = .written;
        if (try self.seedKnownConstructionSchema(call, lexical, actual)) return;
        try self.ensureLegacySchema(call.logical);
        const sources = self.schema_sources.get(.{ .owner = call.logical, .parameter = lexical }) orelse return;
        var reversed: std.ArrayList(ComponentProjection) = .empty;
        defer reversed.deinit(self.gpa);
        for (sources.items) |source| {
            if (@import("builtin").is_test) self.schema_steps += 1;
            if (source.input >= call.arguments.len) continue;
            reversed.clearRetainingCapacity();
            var path = source.path;
            while (path != .root) {
                if (@import("builtin").is_test) self.schema_steps += 1;
                const part = self.schema_paths.items[@intFromEnum(path) - 1];
                try reversed.append(self.gpa, part.step);
                path = part.parent;
            }
            var value = self.values.by_fact.get(call.arguments[source.input]).?;
            var remaining = reversed.items.len;
            while (remaining != 0) {
                remaining -= 1;
                value = try self.values.project(self, value, reversed.items[remaining]);
            }
            if (source.arguments_only)
                try self.values.linkKind(self, value, actual, false, null, .type_arguments)
            else
                try self.values.transport(self, value, actual);
        }
    }

    fn typeInput(self: *RequestFlow, owner: InstanceId, parameter: RepresentationFacts.TypeParameterKey, ty: TypeId) !RequestValues.ValueId {
        const facts = self.out.builder.representation_facts.get(owner).?;
        if (facts.type_parameters.get(parameter)) |known| return self.values.by_fact.get(known).?;
        const value = try self.values.add(self, ty, false);
        try facts.type_parameters.put(self.gpa, parameter, self.values.rootFact(value));
        try self.type_demands.append(self.gpa, .{ .owner = owner, .parameter = parameter });
        return value;
    }

    fn creatorResultInput(self: *RequestFlow, owner: InstanceId, ty: TypeId) !RequestValues.ValueId {
        const facts = self.out.builder.representation_facts.get(owner).?;
        if (facts.creator_result) |known| return self.values.by_fact.get(known).?;
        const value = try self.values.add(self, ty, false);
        facts.creator_result = self.values.rootFact(value);
        return value;
    }

    fn outsideRequestSources(self: *const RequestFlow, owner: InstanceId) bool {
        const rows = self.participating_bodies orelse return false;
        if (owner == .none) return false;
        const logical = self.logical_origins.get(owner) orelse owner;
        return logical.index() < rows.len and !rows[logical.index()];
    }

    fn callTypeInput(self: *RequestFlow, key: CallTypeInputKey, ty: TypeId) !RequestValues.ValueId {
        if (self.call_type_inputs.get(key)) |known| return known;
        _ = try self.typeInput(key.logical, key.parameter, ty);
        const value = try self.values.add(self, ty, false);
        try self.call_type_inputs.put(self.gpa, key, value);
        return value;
    }

    fn bindCallTypeInput(self: *RequestFlow, call: Call, parameter: RepresentationFacts.TypeParameterKey, actual: RequestValues.ValueId, formal: RequestValues.ValueId) !void {
        try self.values.link(self, actual, formal, false);
        const expression = call.sourceExpression() orelse return;
        if (self.call_type_inputs.get(.{ .caller = call.caller, .logical = call.logical, .expression = expression, .placement = call.placement, .parameter = parameter })) |pending|
            try self.values.transport(self, actual, pending);
    }

    fn constructionInput(self: *RequestFlow, owner: InstanceId, parameter: RepresentationFacts.TypeParameterKey, ty: TypeId) !RequestValues.ValueId {
        var key = parameter;
        key.kind = .construction;
        return self.typeInput(owner, key, ty);
    }

    fn seedWritten(self: *RequestFlow, fact: FactId, written: node.TypeRef, within: DeclId, context: InstanceId) !void {
        const pattern = try self.type_uses.read(self, written, within, .ordinary, context);
        try self.values.seed(self, self.values.by_fact.get(fact).?, pattern, context);
    }

    /// Publishes only the final reachable contexts. Discovery's fixed references
    /// retain address-taken, generated and cleanup dependencies; source calls
    /// follow their sealed selected targets instead of provisional defaults.
    /// Work is O(instances + reached call/reference edges), plus rebuilding the
    /// retained key index. The only instance-sized arrays belong to this pass.
    fn publish(gpa: std.mem.Allocator, builder: *TableBuilder, canonical: []const InstanceId, origins: ?*const std.AutoHashMapUnmanaged(InstanceId, InstanceId)) !void {
        const count = builder.instances.items.len;
        std.debug.assert(canonical.len == count);
        const kept = try gpa.alloc(bool, count);
        defer gpa.free(kept);
        @memset(kept, false);
        const remap = try gpa.alloc(InstanceId, count);
        defer gpa.free(remap);
        @memset(remap, .none);
        const reached = try collectReachedInstances(gpa, builder, canonical, origins, null);
        defer gpa.free(reached);
        for (reached) |id| remap[id.index()] = id;
        // Stable original order keeps identity numbering deterministic. Allocate
        // every replacement before transferring ownership or mutating facts.
        var instances: std.ArrayList(Instance) = .empty;
        errdefer {
            for (instances.items) |instance| {
                if (instance.key.input_profiles.len != 0) gpa.free(instance.name);
            }
            instances.deinit(gpa);
        }
        try instances.ensureTotalCapacity(gpa, reached.len);
        var keyed: Chain(.newest_first) = .empty;
        errdefer keyed.deinit(gpa);
        try keyed.reserve(gpa, @intCast(reached.len), reached.len);
        var profile_variants: std.StringHashMapUnmanaged(usize) = .empty;
        defer profile_variants.deinit(gpa);
        for (builder.instances.items, 0..) |instance, old| {
            if (remap[old] == .none) continue;
            std.debug.assert(canonical[old].index() == old);
            kept[old] = true;
            const id = InstanceId.at(@intCast(instances.items.len));
            remap[old] = id;
            try keyed.note(gpa, instance.key.hash(), @intCast(id.index()));
            var published = instance;
            if (instance.key.input_profiles.len != 0) {
                // Profiles carry discovery-local IDs. Only retained variants
                // of this spelling need disambiguation in the emitted module.
                const next = try profile_variants.getOrPut(gpa, instance.name);
                if (!next.found_existing) next.value_ptr.* = 0;
                const spelling = try std.fmt.allocPrint(gpa, "{s}!profiles[{d}]", .{ instance.name, next.value_ptr.* });
                defer gpa.free(spelling);
                var bounded: std.ArrayList(u8) = .empty;
                errdefer bounded.deinit(gpa);
                try symbol_names.appendBounded(gpa, &bounded, spelling);
                published.name = try bounded.toOwnedSlice(gpa);
                next.value_ptr.* += 1;
            }
            instances.appendAssumeCapacity(published);
        }
        // Alias remaps are needed by calls/references, but aliases do not
        // transfer ownership of another retained instance's key or fact row.
        for (0..count) |old| if (!kept[old]) {
            remap[old] = remap[canonical[old].index()];
        };
        var published_facts: RepresentationMap = .empty;
        errdefer published_facts.deinit(gpa);
        try published_facts.ensureTotalCapacity(gpa, @intCast(reached.len));
        var published_roots: std.AutoHashMapUnmanaged(InstanceId, void) = .empty;
        errdefer published_roots.deinit(gpa);
        try published_roots.ensureTotalCapacity(gpa, builder.roots.count());
        var roots = builder.roots.keyIterator();
        while (roots.next()) |root| published_roots.putAssumeCapacity(remap[root.index()], {});
        var published_plans: std.AutoHashMapUnmanaged(InstanceId, ClosureReleasePlan) = .empty;
        errdefer {
            var plans = published_plans.valueIterator();
            while (plans.next()) |plan| gpa.free(plan.calls);
            published_plans.deinit(gpa);
        }
        try published_plans.ensureTotalCapacity(gpa, builder.release_plans.count());
        var old_plans = builder.release_plans.iterator();
        while (old_plans.next()) |entry| {
            if (!kept[entry.key_ptr.index()]) continue;
            const id = remap[entry.key_ptr.index()];
            if (id == .none) continue;
            const calls = try gpa.dupe(ClosureReleaseCall, entry.value_ptr.calls);
            for (calls) |*call| {
                call.callee = remap[call.callee.index()];
                std.debug.assert(call.callee != .none);
            }
            published_plans.putAssumeCapacity(id, .{ .signature = entry.value_ptr.signature, .calls = calls });
        }
        var old_facts = builder.representation_facts.iterator();
        while (old_facts.next()) |entry| {
            const id = remap[entry.key_ptr.index()];
            if (kept[entry.key_ptr.index()]) published_facts.putAssumeCapacity(id, entry.value_ptr.*);
        }
        // No fallible work below this ownership-transfer boundary.
        var facts = published_facts.valueIterator();
        while (facts.next()) |row| {
            if (row.*.erased_callable) |callee| {
                row.*.erased_callable = remap[callee.index()];
                std.debug.assert(row.*.erased_callable.? != .none);
            }
            var calls = row.*.calls.valueIterator();
            while (calls.next()) |callee| {
                callee.* = remap[callee.index()];
                std.debug.assert(callee.* != .none);
            }
        }
        facts = published_facts.valueIterator();
        while (facts.next()) |row| {
            var calls = row.*.placed_calls.valueIterator();
            while (calls.next()) |callee| {
                callee.* = remap[callee.index()];
                std.debug.assert(callee.* != .none);
            }
        }
        facts = published_facts.valueIterator();
        while (facts.next()) |row| {
            var protocols = row.*.protocol_calls.valueIterator();
            while (protocols.next()) |protocol| {
                protocol.callee = remap[protocol.callee.index()];
                std.debug.assert(protocol.callee != .none);
            }
        }
        for (builder.instances.items, 0..) |instance, old| {
            if (kept[old]) {
                if (instance.key.input_profiles.len != 0) gpa.free(instance.name);
                continue;
            }
            gpa.free(instance.key.args);
            gpa.free(instance.key.impl_args);
            gpa.free(instance.key.representations);
            gpa.free(instance.key.parameter_layouts);
            gpa.free(instance.key.input_profiles);
            freeRequestPaths(gpa, instance.key.creator_results);
            freeRequestPaths(gpa, instance.key.schema_requests);
            freeComponentRequests(gpa, instance.key.component_requests);
            freeTypeRequests(gpa, instance.key.type_requests);
            gpa.free(instance.name);
        }
        old_facts = builder.representation_facts.iterator();
        while (old_facts.next()) |entry| if (!kept[entry.key_ptr.index()]) {
            entry.value_ptr.*.deinit(gpa);
            gpa.destroy(entry.value_ptr.*);
        };
        var plans = builder.release_plans.valueIterator();
        while (plans.next()) |plan| gpa.free(plan.calls);
        builder.instances.deinit(gpa);
        builder.keyed.deinit(gpa);
        builder.representation_facts.deinit(gpa);
        builder.release_plans.deinit(gpa);
        builder.roots.deinit(gpa);
        builder.instances = instances;
        builder.keyed = keyed;
        builder.representation_facts = published_facts;
        builder.release_plans = published_plans;
        builder.roots = published_roots;
        builder.reference_targets.clearAndFree(gpa);
        builder.reference_ranges.clearAndFree(gpa);
    }

    fn deinit(self: *RequestFlow) void {
        if (self.participating_bodies) |rows| self.gpa.free(rows);
        var schema_sources = self.schema_sources.valueIterator();
        while (schema_sources.next()) |sources| sources.deinit(self.gpa);
        self.schema_sources.deinit(self.gpa);
        var schema_formals = self.schema_formals.valueIterator();
        while (schema_formals.next()) |roots| roots.deinit(self.gpa);
        self.schema_formals.deinit(self.gpa);
        self.legacy_schema_indexed.deinit(self.gpa);
        self.schema_answers.deinit(self.gpa);
        for (self.schema_nodes.items) |item| self.gpa.free(item.children);
        self.schema_nodes.deinit(self.gpa);
        var schema_outputs = self.schema_outputs.valueIterator();
        while (schema_outputs.next()) |outputs| outputs.deinit(self.gpa);
        self.schema_outputs.deinit(self.gpa);
        self.schema_formal_index.deinit(self.gpa);
        self.schema_input_questions.deinit(self.gpa);
        self.schema_input_pending.deinit(self.gpa);
        if (self.runtime_incoming) |counts| self.gpa.free(counts);
        self.schema_path_index.deinit(self.gpa);
        self.schema_paths.deinit(self.gpa);
        self.type_demands.deinit(self.gpa);
        self.call_type_inputs.deinit(self.gpa);
        self.type_uses.deinit(self.gpa);
        self.values.deinit(self.gpa);
        self.views.deinit(self.gpa);
        self.view_bodies.deinit(self.gpa);
        self.logical_origins.deinit(self.gpa);
        for (self.calls.items) |*call| {
            self.gpa.free(call.arguments);
            self.gpa.free(call.writebacks);
            call.type_arguments.deinit(self.gpa);
            call.schema_arguments.deinit(self.gpa);
        }
        self.calls.deinit(self.gpa);
        self.kept_receipts.deinit(self.receiptAllocator());
    }

    fn receiptAllocator(self: *const RequestFlow) std.mem.Allocator {
        return if (@import("builtin").is_test) self.receipt_allocator orelse self.gpa else self.gpa;
    }

    fn graph(self: *RequestFlow) *RepresentationFacts.Graph {
        return &self.out.builder.representation_graph.?;
    }

    fn createValue(self: *RequestFlow, ty: TypeId, request: bool) !FactId {
        const value_id = try self.values.add(self, ty, request);
        const fact = self.values.rootFact(value_id);
        if (self.view_owner != .none) _ = try self.views.register(self.gpa, fact, self.view_owner, ty);
        return fact;
    }

    fn summaryValue(self: *RequestFlow, owner: InstanceId, ty: TypeId) !FactId {
        const value = try self.values.add(self, ty, false);
        const fact = self.values.rootFact(value);
        _ = try self.views.register(self.gpa, fact, owner, ty);
        return fact;
    }

    fn transport(self: *RequestFlow, source: FactId, destination: FactId) !void {
        try self.graph().connect(source, destination);
        try self.views.forward(self.gpa, source, destination);
        const source_value = self.values.by_fact.get(source);
        const destination_value = self.values.by_fact.get(destination);
        if (source_value == null and destination_value == null) return;
        const a = source_value orelse try self.values.attach(self, source, self.values.typeOf(destination_value.?));
        const b = destination_value orelse try self.values.attach(self, destination, self.values.typeOf(a));
        try self.values.transport(self, a, b);
    }

    fn erasedArguments(self: *RequestFlow, closure: types_mod.ClosureType) ![]FactId {
        const signature = self.out.pool.get(closure.body_signature).callable;
        const params = try self.gpa.dupe(types_mod.CallableParam, self.out.pool.callableParams(signature));
        defer self.gpa.free(params);
        const arguments = try self.gpa.alloc(FactId, params.len);
        errdefer self.gpa.free(arguments);
        for (params, arguments) |param, *argument| {
            const value = try self.values.add(self, param.ty, false);
            argument.* = self.values.rootFact(value);
        }
        return arguments;
    }

    fn noteCall(self: *RequestFlow, call: Call) !void {
        self.calls.append(self.gpa, call) catch |err| {
            self.gpa.free(call.arguments);
            self.gpa.free(call.writebacks);
            return err;
        };
        // Ownership transfers on append. The flow tears down all later errors.
    }

    /// Each newly demanded lexical type input visits only its indexed incoming
    /// call sites. Seeding a symbolic actual may demand another caller input;
    /// the append-only queue closes those dependencies before support roots
    /// are allocated. No body or parameter matcher is rerun.
    fn callTypeSource(self: *const RequestFlow, expression: ExprId, owner: DeclId, ordinal: u32, caller: DeclId) ?types_mod.TypeApplication.Argument {
        const ast = &self.program.ast;
        if (self.typing.call_index.functionValueOf(self.typing, expression)) |value| {
            if (value.target == .declared and value.target.declared == owner) if (ast.bracketTypes(expression)) |brackets| {
                const refs = ast.typeArgs(brackets);
                if (ordinal < refs.len) return .{ .reference = refs[ordinal], .within = caller, .origin = .supplied };
            };
            return null;
        }
        if (self.typing.callTypeDefault(expression, owner, ordinal)) |source| return .{
            .reference = ast.declTypeParams(source.declaration)[source.ordinal].default,
            .within = source.declaration,
            .origin = .defaulted,
        };
        const accepted = self.typing.call_index.callOf(self.typing, expression) orelse return null;
        if (accepted.written_type_arguments and accepted.target == .declared and accepted.target.declared == owner) {
            const refs = ast.typeArgs(ast.bracketTypes(ast.call(expression).callee).?);
            if (ordinal < refs.len) return .{ .reference = refs[ordinal], .within = caller, .origin = .supplied };
        }
        return null;
    }

    /// Logical call discovery has finished. Both query closure and later
    /// materialization consume this one immutable receipt of runtime entries.
    fn runtimeIncoming(self: *RequestFlow, logical_count: usize) ![]const usize {
        if (self.runtime_incoming) |known| {
            std.debug.assert(known.len == logical_count and self.runtime_incoming_calls == self.calls.items.len);
            return known;
        }
        const counts = try self.gpa.alloc(usize, logical_count);
        @memset(counts, 0);
        for (self.calls.items) |call| {
            if (call.site == .address) continue;
            if (call.kept_bound or call.site == .generated or self.typing.call_index.functionValueOf(self.typing, call.sourceExpression().?) == null)
                counts[call.logical.index()] += 1;
        }
        self.runtime_incoming_calls = self.calls.items.len;
        self.runtime_incoming = counts;
        return counts;
    }

    fn closeTypeInputs(self: *RequestFlow, logical_count: usize) !void {
        const incoming = try self.gpa.alloc(std.ArrayList(usize), logical_count);
        defer {
            for (incoming) |*sites| sites.deinit(self.gpa);
            self.gpa.free(incoming);
        }
        @memset(incoming, .empty);
        for (self.calls.items, 0..) |call, ordinal| try incoming[call.logical.index()].append(self.gpa, ordinal);
        _ = try self.runtimeIncoming(logical_count);
        var cursor: usize = 0;
        while (true) {
            try self.values.drain(self);
            if (self.type_uses.admission_cursor < self.type_uses.pending_admissions.items.len) {
                try self.type_uses.closeAdmission(self);
                continue;
            }
            if (self.schema_input_cursor < self.schema_input_pending.items.len) {
                const question = self.schema_input_pending.items[self.schema_input_cursor];
                self.schema_input_cursor += 1;
                try self.closeSchemaInput(question, incoming);
                continue;
            }
            if (cursor == self.type_demands.items.len) break;
            const demand = self.type_demands.items[cursor];
            cursor += 1;
            if (self.outsideRequestSources(demand.owner)) continue;
            const formal_fact = self.out.builder.representation_facts.get(demand.owner).?.type_parameters.get(demand.parameter).?;
            const formal = self.values.by_fact.get(formal_fact).?;
            for (incoming[demand.owner.index()].items) |ordinal| {
                const call = &self.calls.items[ordinal];
                if (self.outsideRequestSources(call.caller)) continue;
                const actual = try self.values.add(self, self.values.typeOf(formal), false);
                try call.type_arguments.put(self.gpa, demand.parameter, self.values.rootFact(actual));
                if (call.protocol != null) {
                    try self.seedInferredConstruction(call.*, demand.parameter, actual);
                    try self.type_uses.seedImplementationArgument(self, call.*, demand.parameter, actual);
                    try self.bindCallTypeInput(call.*, demand.parameter, actual, formal);
                    continue;
                }
                if (call.closed_environment) |environment| {
                    const root = self.values.by_fact.get(environment).?;
                    const ty = RequestValues.ordinaryType(self, self.values.typeOf(root));
                    if (self.out.pool.get(ty) == .closure) {
                        const view = self.out.pool.view();
                        if (ClosedClosureArguments.indexOf(&view, self.out.pool.get(ty).closure, demand.parameter)) |slot| {
                            const closed = try self.values.project(self, root, .{ .type_argument = slot });
                            try self.values.transport(self, closed, actual);
                            try self.bindCallTypeInput(call.*, demand.parameter, actual, formal);
                            continue;
                        }
                    }
                }
                if (call.site != .source)
                    @panic("compiler defect: a generated callable's lexical input was not bound");
                const function_value = self.typing.call_index.functionValueOf(self.typing, call.sourceExpression().?);
                const normal = if (function_value == null) self.typing.call_index.callOf(self.typing, call.sourceExpression().?).? else null;
                const authored_decl: ?DeclId = if (function_value) |value|
                    if (value.target == .declared) value.target.declared else null
                else if (normal.?.target == .declared) normal.?.target.declared else null;
                const target_key = self.out.builder.instances.items[call.logical.index()].key;
                const target = sourceBody(&self.program.ast, self.resolution, self.typing, target_key).?;
                // Discovery already selected the implementation body and
                // copied NormalizedCall.selection.own_args in parameter
                // order. Its own ports therefore read the authored member's
                // accepted provenance at the same ordinal. Enclosing impl
                // ports retain their independent declared owner.
                const authored_owner = if (authored_decl != null and demand.parameter.owner == target.decl)
                    authored_decl.?
                else
                    demand.parameter.owner;
                const caller_key = self.out.builder.instances.items[call.caller.index()].key;
                const caller = sourceBody(&self.program.ast, self.resolution, self.typing, caller_key).?;
                const written = self.callTypeSource(call.sourceExpression().?, authored_owner, demand.parameter.ordinal, caller.decl);
                if (written) |argument| {
                    const pattern = try self.type_uses.read(self, argument.reference, argument.within, .ordinary, call.caller);
                    try self.values.seedAt(self, actual, pattern, call.caller, if (demand.parameter.kind == .construction) .construction else .written);
                } else {
                    try self.seedInferredConstruction(call.*, demand.parameter, actual);
                    // This is the checker’s accepted inferred type argument,
                    // before caller substitution. A symbolic lexical leaf
                    // names an existing caller request port; concrete erased
                    // types supply no qualification and no matching runs here.
                    if (normal) |accepted| if (demand.parameter.owner == target.decl and demand.parameter.ordinal < accepted.selection.own_args.len) {
                        const inferred = self.typing.get(accepted.selection.own_args[demand.parameter.ordinal]);
                        if (inferred == .parameter and !inferred.parameter.length) {
                            // A symbolic logical argument carries the caller's written
                            // qualification. Its inferred construction hints are
                            // per actual input and already arrive through the
                            // accepted schema equations above.
                            const pattern = try self.type_uses.patterns.parameter(self.gpa, .{ .owner = DeclId.at(inferred.parameter.owner), .ordinal = inferred.parameter.index, .kind = .written });
                            try self.values.seed(self, actual, pattern, call.caller);
                        }
                    };
                    try self.type_uses.seedImplementationArgument(self, call.*, demand.parameter, actual);
                }
                try self.bindCallTypeInput(call.*, demand.parameter, actual, formal);
            }
        }
    }
};

fn carriesArray(typing: anytype, ty: TypeId) bool {
    var at = ty;
    while (true) switch (typing.get(at)) {
        .array => return true,
        .borrow => |borrow| at = borrow.referent,
        else => return false,
    };
}

/// Preserve caller requests on arrays and checked collection descriptors.
fn carriesLaneStorage(flow: *RequestFlow, ty: TypeId) bool {
    const view = flow.out.pool.view();
    if (carriesArray(&view, ty)) return true;
    const ordinary = RequestValues.ordinaryType(flow, ty);
    if (view.collectionOf(ordinary) != null) return true;
    const element = RequestValues.checkedViewElement(flow, ordinary) orelse return false;
    return laneScalar(element);
}

fn laneScalar(ty: TypeId) bool {
    return ty == .bool_ or ty.isFloat() or ty.integerInfo() != null;
}

fn requestCreatorResult(pool: anytype, parent: TypeId) ?TypeId {
    return switch (pool.get(parent)) {
        .callable => |signature| signature.result,
        .closure => |closure| if (closure.body_signature == .poison) null else pool.get(closure.body_signature).callable.result,
        else => null,
    };
}

fn componentReceivesRootRequest(typing: anytype, step: ComponentProjection, child: TypeId) bool {
    return step == .element and carriesArray(typing, child);
}

/// Orders a newly enqueued batch only; already pending parents keep their place.
fn sortPendingInstances(instances: []const Instance, pending: []InstanceId) void {
    std.mem.sort(InstanceId, pending, instances, struct {
        fn less(rows: []const Instance, a: InstanceId, b: InstanceId) bool {
            const order = std.mem.order(u8, rows[a.index()].name, rows[b.index()].name);
            return if (order == .eq) a.index() < b.index() else order == .lt;
        }
    }.less);
}

/// Closed logical-body request equations. Concrete instance keys are created
/// only after this pass-wide symbolic closure settles; no pending lower bound
/// is ever interned as a specialization.
const RequestSummaries = struct {
    const Supports = RepresentationFacts.Supports;
    const SupportId = RepresentationFacts.SupportId;
    const OriginId = RepresentationFacts.OriginId;
    const FactId = RepresentationFacts.FactId;
    const Input = union(enum) { value: u32, type_parameter: RepresentationFacts.TypeParameterKey, creator_result, schema: RepresentationFacts.SchemaInputId };
    const Port = struct { input: Input, path: []const ComponentProjection, fact: FactId, origin: OriginId };
    const PathContext = struct {
        pub fn hash(_: @This(), path: []const ComponentProjection) u64 {
            var digest = std.hash.Wyhash.init(0);
            for (path) |step| hashProjection(&digest, step);
            return digest.final();
        }

        pub fn eql(_: @This(), a: []const ComponentProjection, b: []const ComponentProjection) bool {
            return samePath(a, b);
        }
    };
    const Range = struct { start: usize, end: usize };
    const Output = struct { source: FactId, destination: FactId };
    const Call = struct { inputs: []const FactId = &.{}, outputs: std.ArrayList(Output) = .empty };
    const WatchId = enum(u32) {
        none = std.math.maxInt(u32),
        _,

        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const Watch = struct { call: u32, next: WatchId = .none };
    const WatchList = struct { first: WatchId, last: WatchId };

    gpa: std.mem.Allocator,
    flow: *RequestFlow,
    supports: Supports,
    roots: []SupportId = &.{},
    ports: std.ArrayList(Port) = .empty,
    // A walk lends its mutable path only until the next step. Retain one
    // immutable copy per distinct path, independent of input and origin.
    port_paths: std.HashMapUnmanaged([]const ComponentProjection, void, PathContext, std.hash_map.default_max_load_percentage) = .empty,
    by_body: []Range = &.{},
    calls: []Call = &.{},
    body_calls: []std.ArrayList(usize) = &.{},
    // Registration is in call order. Store only distinct fact/call pairs
    // and share one append-only allocation across all watched facts.
    users: std.AutoHashMapUnmanaged(FactId, WatchList) = .empty,
    watches: std.ArrayList(Watch) = .empty,
    nodes: std.ArrayList(FactId) = .empty,
    node_queued: []bool = &.{},
    node_cursor: usize = 0,
    pending: std.ArrayList(usize) = .empty,
    call_queued: []bool = &.{},
    call_cursor: usize = 0,
    updates: usize = 0,
    edge_visits: usize = 0,
    behavior_labels: std.AutoHashMapUnmanaged(InstanceId, []u8) = .empty,
    view_incoming: []const usize = &.{},
    view_evaluator: ?*RequestViewEvaluator = null,
    view_context: InstanceId = .none,
    profile_builder: ?*RequestProfileBuilder = null,
    view_work: RequestViewEvaluator.Work = if (@import("builtin").is_test) .{} else {},

    fn init(flow: *RequestFlow) RequestSummaries {
        return .{ .gpa = flow.gpa, .flow = flow, .supports = Supports.init(flow.gpa) };
    }

    fn deinit(self: *RequestSummaries) void {
        var behavior_labels = self.behavior_labels.valueIterator();
        while (behavior_labels.next()) |label| self.gpa.free(label.*);
        self.behavior_labels.deinit(self.gpa);

        self.supports.deinit();
        self.gpa.free(self.roots);
        self.ports.deinit(self.gpa);
        var paths = self.port_paths.keyIterator();
        while (paths.next()) |path| self.gpa.free(path.*);
        self.port_paths.deinit(self.gpa);
        self.gpa.free(self.by_body);
        for (self.calls) |*call| {
            self.gpa.free(call.inputs);
            call.outputs.deinit(self.gpa);
        }
        self.gpa.free(self.calls);
        for (self.body_calls) |*calls| calls.deinit(self.gpa);
        self.gpa.free(self.body_calls);
        self.users.deinit(self.gpa);
        self.watches.deinit(self.gpa);
        self.nodes.deinit(self.gpa);
        self.gpa.free(self.node_queued);
        self.pending.deinit(self.gpa);
        self.gpa.free(self.call_queued);
    }

    fn watch(self: *RequestSummaries, fact: FactId, call: usize) !void {
        const slot = try self.users.getOrPut(self.gpa, fact);
        if (slot.found_existing and self.watches.items[slot.value_ptr.last.index()].call == call) return;
        const id: WatchId = @enumFromInt(std.math.cast(u32, self.watches.items.len) orelse return error.OutOfMemory);
        if (id == .none) return error.OutOfMemory;
        try self.watches.append(self.gpa, .{ .call = std.math.cast(u32, call) orelse return error.OutOfMemory });
        if (slot.found_existing) {
            self.watches.items[slot.value_ptr.last.index()].next = id;
            slot.value_ptr.last = id;
        } else {
            slot.value_ptr.* = .{ .first = id, .last = id };
        }
    }

    fn request(self: *RequestSummaries, call: usize) !void {
        if (self.call_queued[call]) return;
        try self.pending.append(self.gpa, call);
        self.call_queued[call] = true;
    }

    fn merge(self: *RequestSummaries, fact: FactId, source: SupportId) !void {
        const now = try self.supports.join(self.roots[fact.index()], source);
        if (now == self.roots[fact.index()]) return;
        self.roots[fact.index()] = now;
        self.updates += 1;
        if (!self.node_queued[fact.index()]) {
            try self.nodes.append(self.gpa, fact);
            self.node_queued[fact.index()] = true;
        }
    }

    fn portLess(_: void, a: Port, b: Port) bool {
        if (std.meta.activeTag(a.input) != std.meta.activeTag(b.input)) return @intFromEnum(std.meta.activeTag(a.input)) < @intFromEnum(std.meta.activeTag(b.input));
        return switch (a.input) {
            .value => |parameter| componentRequestLess({}, .{ .parameter = parameter, .path = a.path }, .{ .parameter = b.input.value, .path = b.path }),
            .type_parameter => |parameter| typeRequestLess({}, .{ .parameter = parameter, .path = a.path }, .{ .parameter = b.input.type_parameter, .path = b.path }),
            .creator_result => creatorResultLess({}, .{ .path = a.path }, .{ .path = b.path }),
            .schema => |input| schemaRequestLess({}, .{ .input = input, .path = a.path }, .{ .input = b.input.schema, .path = b.path }),
        };
    }

    fn collectPorts(self: *RequestSummaries, input: Input, root: RequestValues.ValueId) !void {
        const values = &self.flow.values;
        const view = self.flow.out.pool.view();
        const ty = values.typeOf(root);
        // Scalar ports summarize operand dependence through ordinary calls.
        // Array and checked-view modes can specialize runtime storage access.
        if (if (input == .value) laneScalar(ty) or carriesLaneStorage(self.flow, ty) else carriesArray(&view, ty))
            try self.addPort(input, &.{}, values.rootFact(root));
        var walk = try RequestValues.Walk.init(self.gpa, values, root);
        defer walk.deinit();
        while (try walk.next()) |entry| {
            if (input == .schema and self.flow.out.builder.schema_inputs.ports.items[input.schema.index()].arguments_only and (entry.path.len == 0 or entry.path[0] != .type_argument)) continue;
            const child_type = values.typeOf(entry.value);
            if (if (input == .value) carriesLaneStorage(self.flow, child_type) else carriesArray(&view, child_type))
                try self.addPort(input, entry.path, values.rootFact(entry.value));
        }
    }

    fn retainPortPath(self: *RequestSummaries, path: []const ComponentProjection) ![]const ComponentProjection {
        if (path.len == 0) return &.{};
        if (self.port_paths.getKey(path)) |known| return known;
        const owned = try self.gpa.dupe(ComponentProjection, path);
        errdefer self.gpa.free(owned);
        try self.port_paths.putNoClobber(self.gpa, owned, {});
        return owned;
    }

    fn addPort(self: *RequestSummaries, input: Input, path: []const ComponentProjection, fact: FactId) !void {
        const owned = try self.retainPortPath(path);
        try self.ports.append(self.gpa, .{ .input = input, .path = owned, .fact = fact, .origin = @enumFromInt(@as(u32, @intCast(self.ports.items.len + 1))) });
    }

    fn actualFact(self: *const RequestSummaries, call: RequestFlow.Call, port: Port) FactId {
        if (self.flow.outsideRequestSources(call.caller)) return self.flow.unrequested_fact.?;
        const actual = switch (port.input) {
            .value => |parameter| call.arguments[parameter],
            .type_parameter => |parameter| call.type_arguments.get(parameter).?,
            .creator_result => call.creator_result.?,
            .schema => |input| call.schema_arguments.get(input).?,
        };
        const root = self.flow.values.by_fact.get(actual).?;
        var value = root;
        for (port.path) |step| value = self.flow.values.childMap(value).get(step) orelse {
            const ast = &self.flow.program.ast;
            const key = self.flow.out.builder.instances.items[call.logical.index()].key;
            std.debug.print("SCHEMA-MISSING caller={d} logical={d} callee={s} port={any} path={any} value={d} type={d} step={any}\n", .{ @intFromEnum(call.caller), @intFromEnum(call.logical), if (key.body == .declaration) ast.tokenText(ast.declName(key.body.declaration)) else "closure", port.input, port.path, @intFromEnum(value), @intFromEnum(self.flow.values.typeOf(value)), step });
            @panic("compiler defect: closed call topology omitted a requested component");
        };
        return self.flow.values.rootFact(value);
    }

    fn outputs(self: *RequestSummaries, target: *Call, source: FactId, destination: FactId) !void {
        const values = &self.flow.values;
        const a = values.by_fact.get(source) orelse return;
        const b = values.by_fact.get(destination) orelse return;
        // Most direct results have no demanded projections. Publish their
        // only edge without allocating a worklist and a cycle table.
        if (values.childMap(b).iterator().next_child == .none) {
            try target.outputs.append(self.gpa, .{ .source = source, .destination = destination });
            return;
        }
        const ValuePair = struct { source: RequestValues.ValueId, destination: RequestValues.ValueId };
        var pending: std.ArrayList(ValuePair) = .empty;
        defer pending.deinit(self.gpa);
        var seen: std.AutoHashMapUnmanaged(ValuePair, void) = .empty;
        defer seen.deinit(self.gpa);
        try pending.append(self.gpa, .{ .source = a, .destination = b });
        var cursor: usize = 0;
        while (cursor < pending.items.len) : (cursor += 1) {
            const pair = pending.items[cursor];
            const slot = try seen.getOrPut(self.gpa, pair);
            if (slot.found_existing) continue;
            try target.outputs.append(self.gpa, .{ .source = values.rootFact(pair.source), .destination = values.rootFact(pair.destination) });
            var children = values.childMap(pair.destination).iterator();
            while (children.next()) |entry| {
                const child = values.childMap(pair.source).get(entry.key_ptr.*) orelse
                    @panic("compiler defect: closed return topology omitted a demanded component");
                try pending.append(self.gpa, .{ .source = child, .destination = entry.value_ptr.* });
            }
        }
    }

    fn prepare(self: *RequestSummaries, logical_count: usize) !void {
        const flow = self.flow;
        const builder = &flow.out.builder;
        // Borrowed from the producing flow; the summaries finish before it.
        self.view_incoming = try flow.runtimeIncoming(logical_count);
        // A body demands physical components from its actual inputs, and a
        // caller demands components from its callee's outputs. Constructor
        // fields alone do not demand every caller's complete product shape.
        // Schema channels remain bidirectional; mode substitution is below.
        for (flow.calls.items) |*call| {
            const outside_sources = flow.outsideRequestSources(call.caller);
            const facts = builder.representation_facts.get(call.logical).?;
            if (facts.creator_result) |formal_fact| {
                const formal = flow.values.by_fact.get(formal_fact).?;
                const actual_fact = call.creator_result orelse ordinary: {
                    const actual = try flow.values.add(flow, flow.values.typeOf(formal), false);
                    call.creator_result = flow.values.rootFact(actual);
                    break :ordinary flow.values.rootFact(actual);
                };
                if (!outside_sources) try flow.values.linkCall(flow, flow.values.by_fact.get(actual_fact).?, formal);
            }
            for (facts.parameters.items, call.arguments) |formal_fact, actual_fact| {
                const formal = flow.values.by_fact.get(formal_fact).?;
                const actual = flow.values.by_fact.get(actual_fact) orelse try flow.values.attach(flow, actual_fact, flow.values.typeOf(formal));
                if (!outside_sources) try flow.values.linkCall(flow, actual, formal);
            }
            if (outside_sources) continue;
            if (call.result) |result| if (facts.results.items.len != 0) {
                const formal = flow.values.by_fact.get(facts.results.items[0]).?;
                const actual = flow.values.by_fact.get(result).?;
                try flow.values.linkCall(flow, formal, actual);
            };
            if (call.kept_output) |result| if (facts.kept_body_store) |stored| {
                const formal = flow.values.by_fact.get(stored).?;
                const actual = flow.values.by_fact.get(result).?;
                try flow.values.linkCall(flow, formal, actual);
            };
            for (call.writebacks) |writeback| {
                const source = facts.writebacks.get(.{ .parameter = writeback.parameter, .component = .root }) orelse continue;
                const formal = flow.values.by_fact.get(source) orelse try flow.values.attach(flow, source, flow.values.typeOf(flow.values.by_fact.get(facts.parameters.items[writeback.parameter]).?));
                const actual = flow.values.by_fact.get(writeback.destination).?;
                try flow.values.linkCall(flow, formal, actual);
            }
        }
        try flow.values.drain(flow);
        try flow.closeTypeInputs(logical_count);
        self.by_body = try self.gpa.alloc(Range, logical_count);
        self.body_calls = try self.gpa.alloc(std.ArrayList(usize), logical_count);
        @memset(self.body_calls, .empty);
        for (0..logical_count) |ordinal| {
            const start = self.ports.items.len;
            if (flow.outsideRequestSources(.at(@intCast(ordinal)))) {
                self.by_body[ordinal] = .{ .start = start, .end = start };
                continue;
            }
            const facts = builder.representation_facts.get(.at(@intCast(ordinal))).?;
            for (facts.parameters.items, 0..) |fact, parameter| try self.collectPorts(.{ .value = @intCast(parameter) }, flow.values.by_fact.get(fact).?);
            var type_parameters = facts.type_parameters.iterator();
            while (type_parameters.next()) |entry| try self.collectPorts(.{ .type_parameter = entry.key_ptr.* }, flow.values.by_fact.get(entry.value_ptr.*).?);
            if (facts.creator_result) |fact| try self.collectPorts(.creator_result, flow.values.by_fact.get(fact).?);
            var schema_inputs = facts.schema_inputs.iterator();
            while (schema_inputs.next()) |entry| try self.collectPorts(.{ .schema = entry.key_ptr.* }, flow.values.by_fact.get(entry.value_ptr.*).?);
            std.mem.sort(Port, self.ports.items[start..], {}, portLess);
            self.by_body[ordinal] = .{ .start = start, .end = self.ports.items.len };
        }
        flow.graph().solve();
        self.roots = try self.gpa.alloc(SupportId, flow.graph().nodes.items.len);
        @memset(self.roots, .empty);
        self.node_queued = try self.gpa.alloc(bool, self.roots.len);
        @memset(self.node_queued, false);
        self.call_queued = try self.gpa.alloc(bool, flow.calls.items.len);
        @memset(self.call_queued, false);
        self.calls = try self.gpa.alloc(Call, flow.calls.items.len);
        for (self.calls) |*call| call.* = .{};
        const forced = try self.supports.input(.constant);
        for (0..self.roots.len) |ordinal| {
            const fact: FactId = @enumFromInt(@as(u32, @intCast(ordinal)));
            if (flow.graph().lowerBound(fact)) try self.merge(fact, forced);
        }
        for (self.ports.items) |port| try self.merge(port.fact, try self.supports.input(port.origin));
        for (flow.calls.items, self.calls, 0..) |call, *summary, ordinal| {
            try self.body_calls[call.caller.index()].append(self.gpa, ordinal);
            const range = self.by_body[call.logical.index()];
            const ports = self.ports.items[range.start..range.end];
            const inputs = try self.gpa.alloc(FactId, ports.len);
            summary.inputs = inputs;
            if (flow.outsideRequestSources(call.caller)) {
                @memset(inputs, flow.unrequested_fact.?);
                continue;
            }
            for (ports, inputs) |port, *actual| {
                actual.* = self.actualFact(call, port);
                try self.watch(actual.*, ordinal);
            }
            const target = builder.representation_facts.get(call.logical).?;
            if (call.result) |result| if (target.results.items.len != 0) try self.outputs(summary, target.results.items[0], result);
            if (call.kept_output) |result| if (target.kept_body_store) |stored| try self.outputs(summary, stored, result);
            for (call.writebacks) |writeback| {
                const source = target.writebacks.get(.{ .parameter = writeback.parameter, .component = .root }) orelse continue;
                try self.outputs(summary, source, writeback.destination);
            }
            for (summary.outputs.items) |output| try self.watch(output.source, ordinal);
            try self.request(ordinal);
        }
    }

    fn solve(self: *RequestSummaries) !void {
        while (true) {
            while (self.node_cursor < self.nodes.items.len) : (self.node_cursor += 1) {
                const fact = self.nodes.items[self.node_cursor];
                self.node_queued[fact.index()] = false;
                const root = self.roots[fact.index()];
                var edges = self.flow.graph().targets(fact);
                while (edges.next()) |destination| {
                    self.edge_visits += 1;
                    try self.merge(destination, root);
                }
                if (self.users.get(fact)) |users| {
                    var id = users.first;
                    while (id != .none) {
                        const watcher = self.watches.items[id.index()];
                        try self.request(watcher.call);
                        id = watcher.next;
                    }
                }
            }
            if (self.call_cursor == self.pending.items.len) break;
            const ordinal = self.pending.items[self.call_cursor];
            self.call_cursor += 1;
            self.call_queued[ordinal] = false;
            const call = self.flow.calls.items[ordinal];
            const range = self.by_body[call.logical.index()];
            const ports = self.ports.items[range.start..range.end];
            var substitution = try Supports.Substitution.withCapacity(self.gpa, &self.supports, ports.len);
            defer substitution.deinit();
            for (ports, self.calls[ordinal].inputs) |port, actual| substitution.bind(port.origin, self.roots[actual.index()]);
            for (self.calls[ordinal].outputs.items) |output| try self.merge(output.destination, try substitution.apply(self.roots[output.source.index()]));
        }
        // Materialization needs the solved roots, not the work lists.
        self.users.clearAndFree(self.gpa);
        self.watches.clearAndFree(self.gpa);
        self.nodes.clearAndFree(self.gpa);
        self.pending.clearAndFree(self.gpa);
    }
    fn samePath(first: []const ComponentProjection, second: []const ComponentProjection) bool {
        if (first.len != second.len) return false;
        for (first, second) |a, b| if (!std.meta.eql(a, b)) return false;
        return true;
    }

    fn mode(self: *RequestSummaries, substitution: *Supports.Substitution, fact: FactId) !bool {
        if (self.view_evaluator) |evaluator| {
            const answer = try evaluator.mode(fact, RequestViewContext{ .summaries = self });
            if (answer) |known| return known;
        }
        return self.supports.contains(try substitution.apply(self.roots[fact.index()]), .constant);
    }

    fn concreteFact(self: *RequestSummaries, substitution: *Supports.Substitution, graph: *RepresentationFacts.Graph, ids: *std.AutoHashMapUnmanaged(FactId, FactId), fact: FactId) !FactId {
        if (ids.get(fact)) |known| return known;
        const result = try graph.add(try self.mode(substitution, fact));
        try ids.put(self.gpa, fact, result);
        return result;
    }

    fn collectSignature(self: *RequestSummaries, comptime Request: type, substitution: *Supports.Substitution, parameter: anytype, root: RequestValues.ValueId, components: *std.ArrayList(Request)) !void {
        const values = &self.flow.values;
        if (Request == TypeRequest and carriesArray(&self.flow.out.pool, values.typeOf(root)) and try self.mode(substitution, values.rootFact(root))) {
            const owned = try self.gpa.alloc(ComponentProjection, 0);
            errdefer self.gpa.free(owned);
            try components.append(self.gpa, .{ .parameter = parameter, .path = owned });
        }
        var walk = try RequestValues.Walk.init(self.gpa, values, root);
        defer walk.deinit();
        while (try walk.next()) |entry| {
            if (!carriesArray(&self.flow.out.pool, values.typeOf(entry.value))) continue;
            const requested = complete: {
                if (self.view_evaluator) |evaluator| {
                    if (try evaluator.componentMode(values.rootFact(root), entry.path, RequestViewContext{ .summaries = self })) |known| break :complete known;
                }
                break :complete try self.mode(substitution, values.rootFact(entry.value));
            };
            if (requested) {
                const owned = try self.gpa.dupe(ComponentProjection, entry.path);
                errdefer self.gpa.free(owned);
                try components.append(self.gpa, .{ .parameter = parameter, .path = owned });
            }
        }
    }

    fn instanceSubstitution(self: *RequestSummaries, logical: InstanceId, key: InstanceKey) !Supports.Substitution {
        const range = self.by_body[logical.index()];
        const ports = self.ports.items[range.start..range.end];
        var substitution = try Supports.Substitution.withCapacity(self.gpa, &self.supports, ports.len);
        errdefer substitution.deinit();
        var component_cursor: usize = 0;
        var type_cursor: usize = 0;
        var creator_cursor: usize = 0;
        var schema_cursor: usize = 0;
        for (ports) |port| {
            const requested = switch (port.input) {
                .value => |parameter| if (port.path.len == 0)
                    key.representations.len != 0 and key.representations[parameter]
                else selected: {
                    while (component_cursor < key.component_requests.len and componentRequestLess({}, key.component_requests[component_cursor], .{ .parameter = parameter, .path = port.path })) : (component_cursor += 1) {}
                    break :selected component_cursor < key.component_requests.len and key.component_requests[component_cursor].parameter == parameter and samePath(key.component_requests[component_cursor].path, port.path);
                },
                .type_parameter => |parameter| selected: {
                    while (type_cursor < key.type_requests.len and typeRequestLess({}, key.type_requests[type_cursor], .{ .parameter = parameter, .path = port.path })) : (type_cursor += 1) {}
                    break :selected type_cursor < key.type_requests.len and std.meta.eql(key.type_requests[type_cursor].parameter, parameter) and samePath(key.type_requests[type_cursor].path, port.path);
                },
                .creator_result => selected: {
                    while (creator_cursor < key.creator_results.len and creatorResultLess({}, key.creator_results[creator_cursor], .{ .path = port.path })) : (creator_cursor += 1) {}
                    break :selected creator_cursor < key.creator_results.len and samePath(key.creator_results[creator_cursor].path, port.path);
                },
                .schema => |input| selected: {
                    while (schema_cursor < key.schema_requests.len and schemaRequestLess({}, key.schema_requests[schema_cursor], .{ .input = input, .path = port.path })) : (schema_cursor += 1) {}
                    break :selected schema_cursor < key.schema_requests.len and key.schema_requests[schema_cursor].input == input and samePath(key.schema_requests[schema_cursor].path, port.path);
                },
            };
            substitution.bind(port.origin, if (requested) try self.supports.input(.constant) else .empty);
        }
        return substitution;
    }

    // LabelContext compares local modes only within one logical body.
    // The immutable template fixes the sites, including each placement, and
    // its output topology fixes the demanded components. Keep that order once
    // per competing body. Each variant still supplies its own concrete modes.
    fn behaviorSites(self: *RequestSummaries, template: *const RepresentationFacts.Facts) ![]const FactId {
        var sites: std.ArrayList(FactId) = .empty;
        errdefer sites.deinit(self.gpa);
        var expressions = template.expressions.valueIterator();
        while (expressions.next()) |fact| try sites.append(self.gpa, fact.*);
        var placed = template.placed_expressions.valueIterator();
        while (placed.next()) |fact| try sites.append(self.gpa, fact.*);
        try sites.appendSlice(self.gpa, template.parameters.items);
        var types = template.type_parameters.valueIterator();
        while (types.next()) |fact| try sites.append(self.gpa, fact.*);

        const first_result = sites.items.len;
        try sites.appendSlice(self.gpa, template.results.items);
        if (template.kept_body_store) |fact| try sites.append(self.gpa, fact);
        if (template.kept_body_load) |fact| try sites.append(self.gpa, fact);
        var writes = template.writebacks.valueIterator();
        while (writes.next()) |fact| try sites.append(self.gpa, fact.*);
        // Queue roots in template order and follow each distinct output
        // component once. Aliases and cycles share the same value identity.
        var seen: std.AutoHashMapUnmanaged(RequestValueId, void) = .empty;
        defer seen.deinit(self.gpa);
        var pending: std.ArrayList(RequestValueId) = .empty;
        defer pending.deinit(self.gpa);
        const values = &self.flow.values;
        for (sites.items[first_result..]) |fact| {
            if (values.by_fact.get(fact)) |root| try pending.append(self.gpa, root);
        }
        while (pending.pop()) |value| {
            if ((try seen.getOrPut(self.gpa, value)).found_existing) continue;
            try sites.append(self.gpa, values.rootFact(value));
            var children = values.childMap(value).valueIterator();
            while (children.next()) |child| try pending.append(self.gpa, child.*);
        }
        return sites.toOwnedSlice(self.gpa);
    }

    fn behaviorLabel(self: *RequestSummaries, sites: []const FactId, substitution: *Supports.Substitution) ![]u8 {
        const bytes = try self.gpa.alloc(u8, sites.len);
        errdefer self.gpa.free(bytes);
        for (sites, bytes) |fact, *mode_byte| mode_byte.* = @intFromBool(try self.mode(substitution, fact));
        return bytes;
    }

    /// Only closed behaviors are compared. This quotient does not identify
    /// origins, alter request equations, or bound pre-closure shape expansion.
    fn behaviorBase(key: InstanceKey) InstanceKey {
        var reduced = key;
        reduced.component_requests = &.{};
        reduced.input_profiles = &.{};
        reduced.schema_requests = &.{};
        return reduced;
    }

    const BehaviorBaseContext = struct {
        pub fn hash(_: @This(), key: InstanceKey) u64 {
            return behaviorBase(key).hash();
        }
        pub fn eql(_: @This(), a: InstanceKey, b: InstanceKey) bool {
            return behaviorBase(a).eql(behaviorBase(b));
        }
    };

    fn closedBehaviors(self: *RequestSummaries) ![]InstanceId {
        const Partition = RepresentationFacts.BehaviorPartition;
        const Label = struct {
            key: InstanceKey,
            logical: InstanceId,
            local: []const u8,
            release_signature: TypeId,
            // Unmaterialized discovery entries must remain independent.
            missing: InstanceId,
        };
        const LabelContext = struct {
            pub fn hash(_: @This(), label: Label) u64 {
                var digest = std.hash.Wyhash.init(BehaviorBaseContext.hash(.{}, label.key));
                digest.update(label.local);
                std.hash.autoHash(&digest, label.logical);
                std.hash.autoHash(&digest, label.release_signature);
                std.hash.autoHash(&digest, label.missing);
                return digest.final();
            }
            pub fn eql(_: @This(), a: Label, b: Label) bool {
                return a.logical == b.logical and a.release_signature == b.release_signature and a.missing == b.missing and BehaviorBaseContext.eql(.{}, a.key, b.key) and std.mem.eql(u8, a.local, b.local);
            }
        };
        const Slot = struct {
            kind: enum { call, placed, protocol, generated, reference, release },
            role: ProtocolRole = .iterate,
            expression: ExprId = .none,
            schedule: ExprId = .none,
            exit: ExprId = .none,
            ordinal: u32 = 0,
            part: u32 = 0,
        };
        const builder = &self.flow.out.builder;
        const count = builder.instances.items.len;
        const labels = try self.gpa.alloc(Partition.ClassId, count);
        defer self.gpa.free(labels);
        var distinct: std.HashMapUnmanaged(Label, Partition.ClassId, LabelContext, std.hash_map.default_max_load_percentage) = .empty;
        defer distinct.deinit(self.gpa);
        var slots: std.AutoHashMapUnmanaged(Slot, Partition.SlotId) = .empty;
        defer slots.deinit(self.gpa);
        var edges: std.ArrayList(Partition.Edge) = .empty;
        defer edges.deinit(self.gpa);
        for (builder.instances.items, 0..) |instance, ordinal| {
            const id: InstanceId = .at(std.math.cast(u32, ordinal) orelse return error.OutOfMemory);
            const local = self.behavior_labels.get(id);
            const release = builder.release_plans.get(id);
            const logical = self.flow.logical_origins.get(id) orelse id;
            const label: Label = .{ .key = instance.key, .logical = logical, .local = local orelse &.{}, .release_signature = if (release) |plan| plan.signature else .poison, .missing = if (local == null) id else .none };
            const group = try distinct.getOrPut(self.gpa, label);
            if (!group.found_existing) group.value_ptr.* = @enumFromInt(std.math.cast(u32, distinct.count() - 1) orelse return error.OutOfMemory);
            labels[ordinal] = group.value_ptr.*;
        }
        if (distinct.count() == count) {
            const identity = try self.gpa.alloc(InstanceId, count);
            for (identity, 0..) |*id, ordinal| id.* = .at(@intCast(ordinal));
            return identity;
        }
        const class_sizes = try self.gpa.alloc(usize, distinct.count());
        defer self.gpa.free(class_sizes);
        @memset(class_sizes, 0);
        for (labels) |label| class_sizes[@intFromEnum(label)] += 1;
        for (builder.instances.items, 0..) |_, ordinal| {
            if (class_sizes[@intFromEnum(labels[ordinal])] == 1) continue;
            const id: InstanceId = .at(@intCast(ordinal));
            const logical = self.flow.logical_origins.get(id) orelse id;
            const release = builder.release_plans.get(id);
            if (builder.representation_facts.get(id)) |facts| {
                var calls = facts.calls.iterator();
                while (calls.next()) |entry| try behaviorEdge(self.gpa, &slots, &edges, id, entry.value_ptr.*, Slot{ .kind = .call, .expression = entry.key_ptr.* });
                var placed = facts.placed_calls.iterator();
                while (placed.next()) |entry| try behaviorEdge(self.gpa, &slots, &edges, id, entry.value_ptr.*, Slot{ .kind = .placed, .expression = entry.key_ptr.expression, .schedule = entry.key_ptr.placement.schedule, .exit = entry.key_ptr.placement.exit });
                if (facts.erased_callable) |callee|
                    try behaviorEdge(self.gpa, &slots, &edges, id, callee, Slot{ .kind = .generated });
                var protocols = facts.protocol_calls.iterator();
                while (protocols.next()) |entry| try behaviorEdge(self.gpa, &slots, &edges, id, entry.value_ptr.callee, Slot{ .kind = .protocol, .role = entry.key_ptr.role, .expression = entry.key_ptr.expression, .schedule = if (entry.key_ptr.placement) |site| site.schedule else .none, .exit = if (entry.key_ptr.placement) |site| site.exit else .none });
            }
            if (logical.index() < builder.reference_ranges.items.len) {
                const range = builder.reference_ranges.items[logical.index()];
                for (builder.reference_targets.items[range.start..range.end], 0..) |target, index| try behaviorEdge(self.gpa, &slots, &edges, id, target, Slot{ .kind = .reference, .ordinal = std.math.cast(u32, index) orelse return error.OutOfMemory });
            }
            if (release) |plan| for (plan.calls, 0..) |call, index| try behaviorEdge(self.gpa, &slots, &edges, id, call.callee, Slot{ .kind = .release, .ordinal = std.math.cast(u32, index) orelse return error.OutOfMemory, .part = @intFromEnum(call.field) });
        }
        const canonical = try Partition.solve(self.gpa, labels, edges.items);
        errdefer self.gpa.free(canonical);
        const preferred = try self.gpa.alloc(InstanceId, count);
        defer self.gpa.free(preferred);
        @memset(preferred, .none);
        for (canonical, 0..) |group, ordinal| {
            const candidate: InstanceId = .at(@intCast(ordinal));
            const previous = preferred[group.index()];
            if (previous == .none or builder.instances.items[ordinal].key.component_requests.len < builder.instances.items[previous.index()].key.component_requests.len)
                preferred[group.index()] = candidate;
        }
        for (canonical) |*group| group.* = preferred[group.index()];
        return canonical;
    }

    fn behaviorEdge(gpa: std.mem.Allocator, slots: anytype, edges: *std.ArrayList(RepresentationFacts.BehaviorPartition.Edge), source: InstanceId, target: InstanceId, slot: anytype) !void {
        const found = try slots.getOrPut(gpa, slot);
        if (!found.found_existing) found.value_ptr.* = @enumFromInt(std.math.cast(u32, slots.count() - 1) orelse return error.OutOfMemory);
        try edges.append(gpa, .{ .source = source, .target = target, .slot = found.value_ptr.* });
    }

    fn materialize(self: *RequestSummaries, logical_count: usize) !void {
        var profiles = try RequestProfileBuilder.init(self);
        defer profiles.deinit();
        self.profile_builder = &profiles;
        defer self.profile_builder = null;
        const flow = self.flow;
        const builder = &flow.out.builder;
        const templates = try self.gpa.alloc(*const RepresentationFacts.Facts, logical_count);
        defer self.gpa.free(templates);
        for (templates, 0..) |*template, ordinal| template.* = builder.representation_facts.get(.at(@intCast(ordinal))).?;
        var concrete: RepresentationMap = .empty;
        errdefer {
            var rows = concrete.valueIterator();
            while (rows.next()) |row| {
                row.*.deinit(self.gpa);
                self.gpa.destroy(row.*);
            }
            concrete.deinit(self.gpa);
        }
        var graph = RepresentationFacts.Graph.init(self.gpa);
        errdefer graph.deinit();
        var pending: std.ArrayList(InstanceId) = .empty;
        defer pending.deinit(self.gpa);
        var reached: std.AutoHashMapUnmanaged(InstanceId, void) = .empty;
        defer reached.deinit(self.gpa);
        var roots = builder.roots.keyIterator();
        while (roots.next()) |root| {
            const slot = try reached.getOrPut(self.gpa, root.*);
            if (!slot.found_existing) try pending.append(self.gpa, root.*);
        }
        sortPendingInstances(builder.instances.items, pending.items);
        var cursor: usize = 0;
        while (cursor < pending.items.len) : (cursor += 1) {
            const owner = pending.items[cursor];
            const logical = flow.logical_origins.get(owner) orelse owner;
            std.debug.assert(logical.index() < logical_count);
            const template = templates[logical.index()];
            const key = builder.instances.items[owner.index()].key;
            var view_evaluator: RequestViewEvaluator = .{ .gpa = self.gpa, .graph = &flow.views };
            defer {
                if (@import("builtin").is_test) {
                    self.view_work.queries += view_evaluator.work.queries;
                    self.view_work.edges += view_evaluator.work.edges;
                    self.view_work.seed_steps += view_evaluator.work.seed_steps;
                }
                view_evaluator.deinit();
            }
            self.view_context = owner;
            self.view_evaluator = if (flow.view_bodies.contains(logical)) &view_evaluator else null;
            defer self.view_evaluator = null;
            var substitution = try self.instanceSubstitution(logical, key);
            defer substitution.deinit();
            const facts = try RepresentationFacts.insert(self.gpa, &concrete, owner);
            var ids: std.AutoHashMapUnmanaged(FactId, FactId) = .empty;
            defer ids.deinit(self.gpa);
            var expressions = template.expressions.iterator();
            while (expressions.next()) |entry| try facts.expressions.put(self.gpa, entry.key_ptr.*, try self.concreteFact(&substitution, &graph, &ids, entry.value_ptr.*));
            var placed = template.placed_expressions.iterator();
            while (placed.next()) |entry| try facts.placed_expressions.put(self.gpa, entry.key_ptr.*, try self.concreteFact(&substitution, &graph, &ids, entry.value_ptr.*));
            for (template.parameters.items) |fact| try facts.parameters.append(self.gpa, try self.concreteFact(&substitution, &graph, &ids, fact));
            var type_parameters = template.type_parameters.iterator();
            while (type_parameters.next()) |entry| try facts.type_parameters.put(self.gpa, entry.key_ptr.*, try self.concreteFact(&substitution, &graph, &ids, entry.value_ptr.*));
            if (template.creator_result) |fact| facts.creator_result = try self.concreteFact(&substitution, &graph, &ids, fact);
            if (template.kept_body_store) |fact| facts.kept_body_store = try self.concreteFact(&substitution, &graph, &ids, fact);
            if (template.kept_body_load) |fact| facts.kept_body_load = try self.concreteFact(&substitution, &graph, &ids, fact);
            if (template.kept_body_input) |input| facts.kept_body_input = .{
                .fact = try self.concreteFact(&substitution, &graph, &ids, input.fact),
                .parameter = input.parameter,
                .logical_type = input.logical_type,
            };
            var schema_inputs = template.schema_inputs.iterator();
            while (schema_inputs.next()) |entry| try facts.schema_inputs.put(self.gpa, entry.key_ptr.*, try self.concreteFact(&substitution, &graph, &ids, entry.value_ptr.*));
            for (template.results.items) |fact| try facts.results.append(self.gpa, try self.concreteFact(&substitution, &graph, &ids, fact));
            var writes = template.writebacks.iterator();
            while (writes.next()) |entry| try facts.writebacks.put(self.gpa, entry.key_ptr.*, try self.concreteFact(&substitution, &graph, &ids, entry.value_ptr.*));
            facts.calls = try template.calls.clone(self.gpa);
            facts.placed_calls = try template.placed_calls.clone(self.gpa);
            facts.protocol_calls = try template.protocol_calls.clone(self.gpa);
            // Call expressions are indexed per logical body below; no body
            // rewalk or scan of the program participates in this loop.
            for (self.body_calls[logical.index()].items) |call_index| {
                const call = flow.calls.items[call_index];
                var target_key = builder.instances.items[call.logical.index()].key;
                const modes = try self.gpa.alloc(bool, call.arguments.len);
                defer self.gpa.free(modes);
                var any = false;
                for (call.arguments, modes) |argument, *requested| {
                    const value = flow.values.by_fact.get(argument).?;
                    requested.* = carriesLaneStorage(flow, flow.values.typeOf(value)) and try self.mode(&substitution, argument);
                    any = any or requested.*;
                }
                target_key.representations = if (any) modes else &.{};
                var components: std.ArrayList(ComponentRequest) = .empty;
                defer {
                    for (components.items) |component| self.gpa.free(component.path);
                    components.deinit(self.gpa);
                }
                const input_range = self.by_body[call.logical.index()];
                const input_ports = self.ports.items[input_range.start..input_range.end];
                // These are exactly the domain and actual bindings computed
                // by prepare(), not another traversal of projected children.
                for (input_ports, self.calls[call_index].inputs) |port, actual| {
                    if (port.input != .value or port.path.len == 0) continue;
                    const requested = complete: {
                        if (self.view_evaluator) |evaluator| {
                            if (try evaluator.portMode(call.arguments[port.input.value], port.path, RequestViewContext{ .summaries = self })) |known| break :complete known;
                        }
                        break :complete try self.mode(&substitution, actual);
                    };
                    if (!requested) continue;
                    const owned = try self.gpa.dupe(ComponentProjection, port.path);
                    errdefer self.gpa.free(owned);
                    try components.append(self.gpa, .{ .parameter = port.input.value, .path = owned });
                }
                std.mem.sort(ComponentRequest, components.items, {}, componentRequestLess);
                target_key.component_requests = components.items;
                var type_requests: std.ArrayList(TypeRequest) = .empty;
                defer {
                    for (type_requests.items) |type_request| self.gpa.free(type_request.path);
                    type_requests.deinit(self.gpa);
                }
                var arguments = call.type_arguments.iterator();
                while (arguments.next()) |entry| try self.collectSignature(TypeRequest, &substitution, entry.key_ptr.*, flow.values.by_fact.get(entry.value_ptr.*).?, &type_requests);
                std.mem.sort(TypeRequest, type_requests.items, {}, typeRequestLess);
                target_key.type_requests = type_requests.items;
                var creator_results: std.ArrayList(CreatorResultRequest) = .empty;
                defer {
                    for (creator_results.items) |result_request| self.gpa.free(result_request.path);
                    creator_results.deinit(self.gpa);
                }
                for (input_ports, self.calls[call_index].inputs) |port, actual| {
                    if (port.input != .creator_result or !try self.mode(&substitution, actual)) continue;
                    const owned = try self.gpa.dupe(ComponentProjection, port.path);
                    errdefer self.gpa.free(owned);
                    try creator_results.append(self.gpa, .{ .path = owned });
                }
                std.mem.sort(CreatorResultRequest, creator_results.items, {}, creatorResultLess);
                target_key.creator_results = creator_results.items;
                var schema_requests: std.ArrayList(SchemaRequest) = .empty;
                defer {
                    for (schema_requests.items) |schema_request| self.gpa.free(schema_request.path);
                    schema_requests.deinit(self.gpa);
                }
                for (input_ports, self.calls[call_index].inputs) |port, actual| {
                    if (port.input != .schema or !try self.mode(&substitution, actual)) continue;
                    const owned = try self.gpa.dupe(ComponentProjection, port.path);
                    errdefer self.gpa.free(owned);
                    try schema_requests.append(self.gpa, .{ .input = port.input.schema, .path = owned });
                }
                std.mem.sort(SchemaRequest, schema_requests.items, {}, schemaRequestLess);
                target_key.schema_requests = schema_requests.items;
                const input_profiles = try self.gpa.alloc(RequestProfileId, call.arguments.len);
                defer self.gpa.free(input_profiles);
                @memset(input_profiles, .none);
                var keep_profiles = false;
                const function_value = call.sourceExpression() != null and flow.typing.call_index.functionValueOf(flow.typing, call.sourceExpression().?) != null;
                if (call.kept_bound or (call.site == .source and !function_value)) {
                    if (sourceBody(&flow.program.ast, flow.resolution, flow.typing, target_key)) |body| if (body.body != .none) {
                        for (call.arguments, input_profiles, 0..) |argument, *profile, parameter| {
                            // The known ABI receipt supplies only its tagged
                            // body environment; real callback arguments stay
                            // opaque at a function-address creation.
                            if (function_value and parameter + 1 != call.arguments.len) continue;
                            profile.* = try profiles.source(owner, argument);
                            if (!modes[parameter] and try profiles.flatOrdinary(profile.*)) profile.* = .ordinary;
                            keep_profiles = keep_profiles or profile.* != .ordinary;
                        }
                    };
                }
                if (keep_profiles) try profiles.bindRecursive(owner, call.logical, &call, target_key.type_requests, input_profiles);
                target_key.input_profiles = if (keep_profiles) input_profiles else &.{};
                const target = try builder.intern(target_key, flow.program, &flow.out.pool);
                if (target_key.input_profiles.len != 0) try profiles.noteBirth(target.id, owner, call_index);
                if (target.fresh) {
                    builder.request_contexts_created += 1;
                    const logical_target = builder.instances.items[call.logical.index()];
                    builder.instances.items[target.id.index()].array_result = logical_target.array_result;
                    builder.instances.items[target.id.index()].array_value_layouts = logical_target.array_value_layouts;
                    try flow.logical_origins.put(self.gpa, target.id, call.logical);
                }
                if (call.site == .generated) {
                    std.debug.assert(call.placement == null and call.protocol == null and facts.erased_callable == null);
                    facts.erased_callable = target.id;
                } else if (call.protocol) |protocol| {
                    try facts.protocol_calls.put(self.gpa, .{ .expression = call.sourceExpression().?, .placement = call.placement, .role = protocol.role }, .{ .callee = target.id, .trait = protocol.trait, .receiver = protocol.receiver, .answers = protocol.answers });
                } else if (call.placement) |site|
                    try facts.placed_calls.put(self.gpa, .{ .expression = call.sourceExpression().?, .placement = site }, target.id)
                else
                    try facts.calls.put(self.gpa, call.sourceExpression().?, target.id);
            }
            if (facts.erased_callable) |callee| {
                const slot = try reached.getOrPut(self.gpa, callee);
                if (!slot.found_existing) try pending.append(self.gpa, callee);
            }
            var protocol_targets = facts.protocol_calls.valueIterator();
            while (protocol_targets.next()) |selected| {
                const slot = try reached.getOrPut(self.gpa, selected.callee);
                if (!slot.found_existing) try pending.append(self.gpa, selected.callee);
            }
            const queued_from = pending.items.len;
            var calls = facts.calls.valueIterator();
            while (calls.next()) |callee| {
                const slot = try reached.getOrPut(self.gpa, callee.*);
                if (!slot.found_existing) try pending.append(self.gpa, callee.*);
            }
            var placed_calls = facts.placed_calls.valueIterator();
            while (placed_calls.next()) |callee| {
                const slot = try reached.getOrPut(self.gpa, callee.*);
                if (!slot.found_existing) try pending.append(self.gpa, callee.*);
            }
            const references = builder.reference_ranges.items[logical.index()];
            for (builder.reference_targets.items[references.start..references.end]) |callee| {
                const slot = try reached.getOrPut(self.gpa, callee);
                if (!slot.found_existing) try pending.append(self.gpa, callee);
            }
            sortPendingInstances(builder.instances.items, pending.items[queued_from..]);
        }
        var variants: std.HashMapUnmanaged(InstanceKey, usize, BehaviorBaseContext, std.hash_map.default_max_load_percentage) = .empty;
        defer variants.deinit(self.gpa);
        for (pending.items) |owner| {
            const key = builder.instances.items[owner.index()].key;
            const slot = try variants.getOrPut(self.gpa, key);
            if (!slot.found_existing) slot.value_ptr.* = 0;
            slot.value_ptr.* += 1;
        }
        var sites_by_body: std.AutoHashMapUnmanaged(InstanceId, []const FactId) = .empty;
        defer {
            var rows = sites_by_body.valueIterator();
            while (rows.next()) |sites| self.gpa.free(sites.*);
            sites_by_body.deinit(self.gpa);
        }
        for (pending.items) |owner| {
            const key = builder.instances.items[owner.index()].key;
            if (variants.get(key).? == 1) continue;
            const logical = flow.logical_origins.get(owner) orelse owner;
            var view_evaluator: RequestViewEvaluator = .{ .gpa = self.gpa, .graph = &flow.views };
            defer {
                if (@import("builtin").is_test) {
                    self.view_work.queries += view_evaluator.work.queries;
                    self.view_work.edges += view_evaluator.work.edges;
                    self.view_work.seed_steps += view_evaluator.work.seed_steps;
                }
                view_evaluator.deinit();
            }
            self.view_context = owner;
            self.view_evaluator = if (flow.view_bodies.contains(logical)) &view_evaluator else null;
            defer self.view_evaluator = null;
            var substitution = try self.instanceSubstitution(logical, key);
            defer substitution.deinit();
            {
                const entry = try sites_by_body.getOrPut(self.gpa, logical);
                if (!entry.found_existing) {
                    entry.value_ptr.* = &.{};
                    entry.value_ptr.* = try self.behaviorSites(templates[logical.index()]);
                }
                const label = try self.behaviorLabel(entry.value_ptr.*, &substitution);
                errdefer self.gpa.free(label);
                try self.behavior_labels.put(self.gpa, owner, label);
            }
        }
        var old = builder.representation_facts.valueIterator();
        while (old.next()) |row| {
            row.*.deinit(self.gpa);
            self.gpa.destroy(row.*);
        }
        builder.representation_facts.deinit(self.gpa);
        builder.representation_facts = concrete;
        builder.representation_graph.?.deinit();
        builder.representation_graph = graph;
    }
};

/// Conservative absence uses only checker-owned source observations and the
/// canonical logical discovery already completed. Unselected free bodies may
/// be ignored, but non-body/member recipes can supply a different body and
/// therefore retain the full solver globally. No source or bound is rematched.
/// Only a complete index of local written function sources certifies absence.
/// Other declaration recipes can contribute requests without a call edge.
fn localRepresentationSources(program: *const ExpandedProgram, resolution: *const Resolution, typing: *const Typing) ?*const types_mod.RepresentationSourceOwners {
    const owners = typing.representationSourceOwners() orelse return null;
    const ast = &program.ast;
    var source_owners = owners.keyIterator();
    while (source_owners.next()) |owner| {
        if (owner.* == .none or owner.index() >= ast.declCount()) return null;
        if (ast.declTag(owner.*) != .function or ast.declBody(owner.*) == .none or ast.declIsExtern(owner.*)) return null;
        if (resolution.implEnclosing(owner.*) != .none or resolution.signatures.traitOf(ast, owner.*) != null) return null;
    }
    return owners;
}

fn representationBodySeed(program: *const ExpandedProgram, resolution: *const Resolution, typing: *const Typing, owners: *const types_mod.RepresentationSourceOwners, key: InstanceKey) ?bool {
    if (key.hasSuppliedRepresentationInputs()) return true;
    const source = sourceBody(&program.ast, resolution, typing, key) orelse switch (key.body) {
        .closure_release, .erased_entry, .erased_settle, .built_in => return false,
        else => return null,
    };
    return owners.contains(source.decl);
}

/// A direct, non-generic call returning only a primitive and having no
/// writeback or retained callable channel carries no representation request
/// back to its caller. A requested caller can still reach it along the
/// forward edge, and a request written in the callee still seeds that body.
fn callCanCarryRequestToCaller(flow: *const RequestFlow, call: RequestFlow.Call) bool {
    if (call.site != .source or call.writebacks.len != 0 or call.protocol != null or
        call.closed_environment != null or call.creator_result != null or
        call.kept_bound or call.kept_input or call.kept_output != null) return true;
    if (flow.typing.call_index.functionValueOf(flow.typing, call.site.source) != null) return true;
    const key = flow.out.builder.instances.items[call.logical.index()].key;
    if (key.body != .declaration or key.args.len != 0 or key.impl_args.len != 0) return true;
    const declaration = key.body.declaration;
    if (flow.resolution.implEnclosing(declaration) != .none) return true;
    const result = flow.typing.declReturn(declaration);
    return !(result == .unit or result == .bool_ or result.isFloat() or result.integerInfo() != null);
}

/// Known requests originate in written source or a supplied request context.
/// It can return to that source's callers and then enter their dependencies.
/// Independent callers of a shared ordinary helper do not receive each
/// other's inputs. Unavailable source/edge metadata retains the full solver.
/// This graph does not certify value provenance: the original profile and
/// mode evaluators still answer that separate question conservatively.
/// Storage/work are O(local sources + logical bodies + actual call/reference
/// arcs), once per program. Each arc enters two adjacency lists and is visited
/// at most once by each of the two worklists; no body owns a program-sized row.
fn representationParticipants(flow: *RequestFlow, logical_count: usize) !?[]const bool {
    const owners = localRepresentationSources(flow.program, flow.resolution, flow.typing) orelse return null;
    const gpa = flow.gpa;
    const builder = &flow.out.builder;
    if (builder.reference_ranges.items.len != logical_count) return null;
    const outgoing = try gpa.alloc(std.ArrayList(InstanceId), logical_count);
    @memset(outgoing, .empty);
    defer {
        for (outgoing) |*rows| rows.deinit(gpa);
        gpa.free(outgoing);
    }
    const incoming = try gpa.alloc(std.ArrayList(InstanceId), logical_count);
    @memset(incoming, .empty);
    defer {
        for (incoming) |*rows| rows.deinit(gpa);
        gpa.free(incoming);
    }
    for (flow.calls.items) |call| {
        if (call.caller.index() >= logical_count or call.logical.index() >= logical_count) return null;
        try outgoing[call.caller.index()].append(gpa, call.logical);
        if (callCanCarryRequestToCaller(flow, call))
            try incoming[call.logical.index()].append(gpa, call.caller);
    }
    for (builder.reference_ranges.items, 0..) |range, ordinal| {
        if (range.start > range.end or range.end > builder.reference_targets.items.len) return null;
        for (builder.reference_targets.items[range.start..range.end]) |target| {
            if (target.index() >= logical_count) return null;
            try outgoing[ordinal].append(gpa, target);
            try incoming[target.index()].append(gpa, .at(@intCast(ordinal)));
        }
    }
    const affected = try gpa.alloc(bool, logical_count);
    errdefer gpa.free(affected);
    @memset(affected, false);
    var pending: std.ArrayList(InstanceId) = .empty;
    defer pending.deinit(gpa);
    for (builder.instances.items[0..logical_count], 0..) |instance, ordinal| {
        // Initial externally supplied/unknown channels keep the complete
        // solver; the source-only certificate does not interpret new keys.
        if (instance.key.hasSuppliedRepresentationInputs()) {
            gpa.free(affected);
            return null;
        }
        const seed = representationBodySeed(flow.program, flow.resolution, flow.typing, owners, instance.key) orelse {
            gpa.free(affected);
            return null;
        };
        if (seed) {
            affected[ordinal] = true;
            try pending.append(gpa, .at(@intCast(ordinal)));
        }
    }
    var cursor: usize = 0;
    while (cursor < pending.items.len) : (cursor += 1) for (incoming[pending.items[cursor].index()].items) |parent| {
        if (affected[parent.index()]) continue;
        affected[parent.index()] = true;
        try pending.append(gpa, parent);
    };
    cursor = 0;
    while (cursor < pending.items.len) : (cursor += 1) for (outgoing[pending.items[cursor].index()].items) |child| {
        if (affected[child.index()]) continue;
        affected[child.index()] = true;
        try pending.append(gpa, child);
    };
    return affected;
}

fn representationSourcesMayBeReached(program: *const ExpandedProgram, resolution: *const Resolution, typing: *const Typing, builder: *const TableBuilder) bool {
    const owners = localRepresentationSources(program, resolution, typing) orelse return true;
    for (builder.instances.items) |instance| {
        if (representationBodySeed(program, resolution, typing, owners, instance.key) orelse true) return true;
    }
    return false;
}

fn settleRepresentationRequests(gpa: std.mem.Allocator, program: *const ExpandedProgram, resolution: *const Resolution, typing: *const Typing, disposals: *const DisposalPlan, sink: *Sink, out: *Instantiation, receipt_allocator: ReceiptAllocator) !void {
    if (!representationSourcesMayBeReached(program, resolution, typing, &out.builder)) {
        // Physical discovery can replace tentative targets even when no
        // body requests SIMD. Publish those targets without a SIMD graph.
        if (typing.columnar_bindings.count() != 0 or typing.columnar_fields.len != 0 or
            out.builder.reaches_physical_result or out.builder.has_growable_construction)
        {
            const identity = try gpa.alloc(InstanceId, out.builder.instances.items.len);
            defer gpa.free(identity);
            for (identity, 0..) |*id, ordinal| id.* = .at(@intCast(ordinal));
            try RequestFlow.publish(gpa, &out.builder, identity, null);
        }
        var facts = out.builder.representation_facts.valueIterator();
        while (facts.next()) |row| row.*.seal(null);
        return;
    }
    std.debug.assert(out.builder.representation_graph == null);
    out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
    var flow: RequestFlow = .{ .gpa = gpa, .program = program, .resolution = resolution, .typing = typing, .disposals = disposals, .sink = sink, .out = out, .receipt_allocator = receipt_allocator };
    defer flow.deinit();
    const logical_count = out.builder.instances.items.len;
    for (0..logical_count) |ordinal| try RequestBody.build(&flow, .at(@intCast(ordinal)));
    const body_values = flow.values.nodes.len;
    flow.views.freezePhysical();
    var kept_protocols = RequestKeptProtocols.init(&flow);
    defer kept_protocols.deinit();
    try kept_protocols.publish(logical_count);
    try kept_protocols.bindEntries();
    flow.participating_bodies = try representationParticipants(&flow, logical_count);
    if (flow.participating_bodies != null) flow.unrequested_fact = try flow.graph().add(false);
    flow.views.freeze();
    var summaries = RequestSummaries.init(&flow);
    defer summaries.deinit();
    try summaries.prepare(logical_count);
    try summaries.solve();
    try summaries.materialize(logical_count);
    const canonical = try summaries.closedBehaviors();
    defer gpa.free(canonical);
    try RequestFlow.publish(gpa, &out.builder, canonical, &flow.logical_origins);
    if (@import("builtin").is_test) {
        out.builder.request_work = .{
            .values = flow.values.nodes.len,
            .body_values = body_values,
            .bounded_source_domain = flow.participating_bodies != null,
            .type_patterns = flow.type_uses.patterns.nodes.len,
            .normalized_type_uses = flow.type_uses.normalized.count(),
            .type_inputs = flow.type_demands.items.len,
            .view_nodes = flow.views.nodes.len,
            .view_queries = summaries.view_work.queries,
            .view_edges = summaries.view_work.edges,
            .view_seed_steps = summaries.view_work.seed_steps,
            .schema_paths = flow.schema_paths.items.len,
            .schema_sources = flow.schema_source_edges,
            .schema_steps = flow.schema_steps,
            .projection_events = flow.values.shape_work.projection_events,
            .unique_projections = flow.values.projection_progress.len,
            .incident_visits = flow.values.shape_work.incident_visits,
            .max_degree = flow.values.shape_work.max_degree,
            .transport_edges = flow.values.edges.count(),
        };
        if (flow.values.ancestry) |ancestry| {
            out.builder.request_work.ancestry_queries = ancestry.queries;
            out.builder.request_work.ancestry_work = ancestry.probes;
            out.builder.request_work.ancestry_keys = ancestry.keys.count();
            out.builder.request_work.ancestry_nodes = ancestry.values.nodes.items.len;
        }
    }
    flow.graph().solve();
    flow.graph().seal();
    var facts = out.builder.representation_facts.valueIterator();
    while (facts.next()) |row| row.*.seal(flow.graph());
}

const RequestBody = struct {
    const FactId = RepresentationFacts.FactId;
    const Definition = struct { fact: FactId, stamp: usize };
    const Change = struct { binding: BindingId, previous: ?Definition };
    const Delta = struct { before: ?Definition, after: ?Definition };
    const Deltas = std.AutoHashMapUnmanaged(BindingId, Delta);
    const Reads = struct { initial: Definition, uses: std.ArrayList(FactId) = .empty };
    const Loop = struct {
        mark: usize,
        stamp: usize,
        result: ?FactId,
        reads: std.AutoHashMapUnmanaged(BindingId, Reads) = .empty,
        backedges: std.ArrayList(Deltas) = .empty,
        exits: std.ArrayList(Deltas) = .empty,
        fn deinit(self: *Loop, gpa: std.mem.Allocator) void {
            var reads = self.reads.valueIterator();
            while (reads.next()) |entry_read| entry_read.uses.deinit(gpa);
            self.reads.deinit(gpa);
            for (self.backedges.items) |*edge| edge.deinit(gpa);
            for (self.exits.items) |*edge| edge.deinit(gpa);
            self.backedges.deinit(gpa);
            self.exits.deinit(gpa);
        }
    };
    const ConstructionSite = struct { expression: ExprId, placement: ?@import("../ownership/cfg.zig").Placement };
    const ConstructionPattern = union(enum) { pending, unknown, known: RequestPatterns.Id };
    flow: *RequestFlow,
    owner: InstanceId,
    facts: *RepresentationFacts.Facts,
    source: SourceBody,
    instance: types_mod.Instantiation,
    bindings: std.AutoHashMapUnmanaged(BindingId, Definition) = .empty,
    binding_patterns: std.AutoHashMapUnmanaged(BindingId, RequestPatterns.Id) = .empty,
    construction_patterns: std.AutoHashMapUnmanaged(ConstructionSite, ConstructionPattern) = .empty,
    construction_calls: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    creator_seeded: std.AutoHashMapUnmanaged(ConstructionSite, void) = .empty,
    construction_call_scopes: std.AutoHashMapUnmanaged(ConstructionSite, RequestTypeUses.Scope) = .empty,
    construction_arguments: std.AutoHashMapUnmanaged(struct { call: ExprId, argument: ExprId }, u32) = .empty,
    changes: std.ArrayList(Change) = .empty,
    loops: std.ArrayList(*Loop) = .empty,
    stamp: usize = 0,
    execution: ?*RequestExecution = null,
    placement: ?@import("../ownership/cfg.zig").Placement = null,
    unplaced_calls: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    placed_calls: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    alias_inputs: @import("../ownership/cfg.zig").OpRange = .{ .start = 0, .end = 0 },
    protocol_results: std.AutoHashMapUnmanaged(RepresentationFacts.ProtocolSite, FactId) = .empty,

    /// The ABI receives unknown runtime arguments. Its compile-time lexical
    /// environment is a separate request channel bound by the source address
    /// creation and forwarded to the known closure through a generated edge.
    fn buildErasedEntry(flow: *RequestFlow, owner: InstanceId) !bool {
        const key = flow.out.builder.instances.items[owner.index()].key;
        if (key.body != .erased_entry) return false;
        const callable = key.body.erased_entry.callable;
        if (flow.out.pool.get(callable) != .closure) return false;
        const closure = flow.out.pool.get(callable).closure;
        // Captured storage profiles remain on their existing route until
        // their per-value environment binding is qualified independently.
        if (closure.environment != .unit) return false;
        const target = flow.out.table().lookupClosure(&flow.out.pool, closure) orelse
            @panic("compiler defect: an erased entry's closure was not discovered");
        const facts = flow.out.builder.representation_facts.get(owner).?;
        const owned_call: RequestFlow.Call = owned: {
            const arguments = try flow.erasedArguments(closure);
            errdefer flow.gpa.free(arguments);
            try facts.parameters.appendSlice(flow.gpa, arguments);
            const environment = try flow.values.add(flow, callable, false);
            const count = ClosedClosureArguments.count(&flow.out.pool.view(), closure);
            for (0..count) |ordinal| {
                const argument = ClosedClosureArguments.at(&flow.out.pool.view(), closure, ordinal).?;
                switch (flow.out.pool.get(RequestValues.ordinaryType(flow, argument.ty))) {
                    .array, .struct_, .enum_, .closure => {},
                    else => continue,
                }
                const input = try flow.typeInput(owner, argument.parameter, argument.ty);
                const child = try flow.values.project(flow, environment, .{ .type_argument = std.math.cast(u32, ordinal) orelse return error.OutOfMemory });
                try flow.values.transport(flow, input, child);
            }
            const answer = flow.out.pool.get(closure.body_signature).callable.result;
            const expected = try flow.creatorResultInput(owner, answer);
            const result = try flow.values.add(flow, answer, false);
            try facts.results.append(flow.gpa, flow.values.rootFact(result));
            break :owned .{ .caller = owner, .site = .{ .generated = .erased_closure }, .logical = target, .arguments = arguments, .result = flow.values.rootFact(result), .closed_environment = flow.values.rootFact(environment), .creator_result = flow.values.rootFact(expected), .writebacks = &.{} };
        };
        try flow.noteCall(owned_call);
        return true;
    }

    fn build(flow: *RequestFlow, owner: InstanceId) !void {
        const previous_shape_body = flow.shape_body;
        flow.shape_body = owner;
        defer flow.shape_body = previous_shape_body;
        if (try buildErasedEntry(flow, owner)) return;
        const key = flow.out.builder.instances.items[owner.index()].key;
        const facts = flow.out.builder.representation_facts.get(owner).?;
        const ast = &flow.program.ast;
        const source = sourceBody(ast, flow.resolution, flow.typing, key) orelse return;
        const parameters = typecheck.bodyParametersOf(ast, flow.resolution, flow.typing, source.decl);
        const instance = try parameters.instantiation(flow.gpa, key.body, source.decl, key.args, key.self_ty, key.impl_args);
        defer flow.gpa.free(instance.args);
        const previous_view_owner = flow.view_owner;
        flow.view_owner = owner;
        defer flow.view_owner = previous_view_owner;
        var body: RequestBody = .{ .flow = flow, .owner = owner, .facts = facts, .source = source, .instance = instance };
        defer body.bindings.deinit(flow.gpa);
        defer body.binding_patterns.deinit(flow.gpa);
        defer body.construction_patterns.deinit(flow.gpa);
        defer body.construction_calls.deinit(flow.gpa);
        defer body.creator_seeded.deinit(flow.gpa);
        defer body.construction_call_scopes.deinit(flow.gpa);
        defer body.construction_arguments.deinit(flow.gpa);
        defer body.changes.deinit(flow.gpa);
        defer body.loops.deinit(flow.gpa);
        defer body.unplaced_calls.deinit(flow.gpa);
        defer body.placed_calls.deinit(flow.gpa);
        defer body.protocol_results.deinit(flow.gpa);
        const execution_key: @import("../ownership/cfg.zig").ValueFlow.BodyKey = if (key.body == .closure)
            .{ .closure = flow.typing.closureOf(key.body.closure).expr }
        else
            .{ .declaration = source.decl };
        // Generated constructors borrow their enclosing declaration only for
        // generic scope. They have no authored execution stream of their own.
        const execution_body = if (source.body == .none) null else flow.disposals.value_flow.bodyFor(execution_key);
        var writeback_bindings: std.AutoHashMapUnmanaged(BindingId, void) = .empty;
        defer writeback_bindings.deinit(flow.gpa);
        if (execution_body) |execution| for (flow.disposals.value_flow.writebacksOf(execution)) |binding| {
            try writeback_bindings.put(flow.gpa, binding, {});
        };
        const written = if (key.body == .closure)
            ast.lambda(flow.typing.closureOf(key.body.closure).expr).params
        else
            ast.declParams(source.decl);
        std.debug.assert(key.representations.len == 0 or key.representations.len == source.inputCount());
        var component_cursor: usize = 0;
        for (0..source.inputCount()) |ordinal| {
            const binding = source.inputBinding(ordinal);
            const pattern = if (ordinal < written.len)
                try flow.type_uses.read(flow, written[ordinal].written, source.decl, .ordinary, owner)
            else captured: {
                const expression = ast.withoutGroups(source.captures[ordinal - source.params.len].source);
                if (ast.exprTag(expression) != .name_ref) break :captured RequestPatterns.Id.ordinary;
                const original = flow.resolution.targetOf(expression);
                break :captured try flow.type_uses.bindingPattern(flow, original, source.decl, owner);
            };
            const supplied = key.representations.len != 0 and key.representations[ordinal];
            const fact = try flow.createValue(try body.through(flow.typing.bindingType(binding)), supplied);
            try facts.parameters.append(flow.gpa, fact);
            flow.views.input(fact, @intCast(ordinal));
            // Canonical signatures group paths by parameter. Consume each
            // request once instead of rescanning the full list per parameter.
            while (component_cursor < key.component_requests.len and key.component_requests[component_cursor].parameter == ordinal) : (component_cursor += 1) {
                const component = key.component_requests[component_cursor];
                var value = flow.values.by_fact.get(fact).?;
                for (component.path) |step| value = try flow.values.project(flow, value, step);
                try flow.graph().connect(try flow.graph().add(true), flow.values.rootFact(value));
            }
            try body.binding_patterns.put(flow.gpa, binding, pattern);
            try body.define(binding, fact);
            try flow.values.indexFormalSchema(flow, flow.values.by_fact.get(fact).?, pattern, owner, @intCast(ordinal));
            if (writeback_bindings.contains(binding)) {
                const exit = try flow.createValue(try body.through(flow.typing.bindingType(binding)), false);
                try body.seedBinding(binding, exit);
                try facts.writebacks.put(flow.gpa, .{ .parameter = @intCast(ordinal), .component = .root }, exit);
            }
        }
        std.debug.assert(component_cursor == key.component_requests.len);
        const answer = try body.through(source.returns);
        const result_written = if (key.body == .closure)
            ast.lambda(flow.typing.closureOf(key.body.closure).expr).result
        else
            ast.declReturnRef(source.decl);
        try facts.results.append(flow.gpa, try flow.createValue(answer, false));
        try flow.seedWritten(facts.results.items[0], result_written, source.decl, owner);
        const used_execution = if (execution_body) |execution| try body.fromFlow(execution) else false;
        if (!used_execution) {
            if (source.body != .none) {
                const tail = try body.expr(source.body);
                try flow.transport(tail, facts.results.items[0]);
            }
            if (source.body != .none and try body.through(flow.typing.exprType(source.body)) != .never)
                try body.publishWritebacks();
        }
        // The same written call can run only as scheduled executions. Keep
        // those exact rows rather than an invented ordinary/null-site call.
        // Other logical expansion/default call provenance is left intact.
        var placed_calls = body.placed_calls.keyIterator();
        while (placed_calls.next()) |expression| {
            if (!body.unplaced_calls.contains(expression.*)) _ = facts.calls.remove(expression.*);
        }
    }

    /// Control order, joins, loop edges and disposal placement come from the
    /// ownership producer. Specialized alias/capture operations are connected
    /// in the following migration slice; no new source restriction is added.
    fn fromFlow(self: *RequestBody, source: @import("../ownership/cfg.zig").ValueFlow.Body) !bool {
        const execution = &self.flow.disposals.value_flow;
        const operations = execution.operations.slice();
        for (source.blocks.start..source.blocks.end) |block_ordinal| {
            const range = execution.blocks[block_ordinal].operations;
            for (range.start..range.end) |ordinal| {
                const tag = operations.items(.tag)[ordinal];
                if (tag == .lent) return false;
                if (tag == .value and (operations.items(.projection)[ordinal] != .field or self.flow.program.ast.exprTag(operations.items(.expression)[ordinal]) != .lambda)) return false;
            }
        }
        try self.flow.view_bodies.put(self.flow.gpa, self.owner, {});
        var consumer = try RequestExecution.init(self, source);
        defer consumer.deinit();
        self.execution = &consumer;
        defer {
            self.execution = null;
            self.placement = null;
            self.flow.view_site = null;
        }
        try consumer.run();
        return true;
    }

    fn expressionFact(self: *RequestBody, id: ExprId) ?FactId {
        return if (self.placement) |site|
            self.facts.placed_expressions.get(.{ .expression = id, .placement = site })
        else
            self.facts.expressions.get(id);
    }

    fn noteExpression(self: *RequestBody, id: ExprId, fact: FactId) !void {
        if (self.placement) |site|
            try self.facts.placed_expressions.put(self.flow.gpa, .{ .expression = id, .placement = site }, fact)
        else
            try self.facts.expressions.put(self.flow.gpa, id, fact);
    }

    fn executeBlock(self: *RequestBody, id: @import("../ownership/cfg.zig").BlockId) !void {
        const execution = &self.flow.disposals.value_flow;
        const execution_block = execution.blocks[id.index()];
        const operations = execution.operations.slice();
        var op: usize = execution_block.operations.start;
        var value: usize = execution_block.values.start;
        while (op < execution_block.operations.end or value < execution_block.values.end) {
            if (value < execution_block.values.end and (op == execution_block.operations.end or execution.values[value].after_ops <= operations.items(.ordinal)[op])) {
                const event = execution.values[value];
                self.flow.view_site = .{ .expression = event.expression, .site = .{ .event = .at(@intCast(value)) } };
                self.placement = event.placement;
                value += 1;
                if (event.source != .none or self.flow.program.ast.exprTag(event.expression) == .block) {
                    const ty = try self.through(self.flow.typing.exprType(event.expression));
                    const destination = self.expressionFact(event.expression) orelse fresh: {
                        const fact = try self.flow.createValue(ty, false);
                        try self.noteExpression(event.expression, fact);
                        break :fresh fact;
                    };
                    if (event.source != .none) {
                        try self.join(try self.expr(event.source), destination);
                        if (self.flow.program.ast.exprTag(event.expression) == .conditional and (laneScalar(ty) or self.isArray(ty)))
                            try self.execution.?.connectGuard(destination);
                    }
                } else _ = try self.expr(event.expression);
                continue;
            }
            const ordinal = op;
            op += 1;
            self.placement = operations.items(.placement)[ordinal];
            self.flow.view_site = .{ .expression = operations.items(.expression)[ordinal], .site = .{ .operation = .at(@intCast(ordinal)) } };
            switch (operations.items(.tag)[ordinal]) {
                .read, .consume => _ = try self.expr(operations.items(.expression)[ordinal]),
                .init => {
                    const binding = operations.items(.place)[ordinal].root;
                    if (binding == .none) continue;
                    const source = operations.items(.source)[ordinal];
                    if (source == .none and self.bindings.contains(binding)) continue;
                    if (operations.items(.replaces)[ordinal]) {
                        if (source != .none) try self.writePlace(operations.items(.expression)[ordinal], try self.expr(source));
                    } else {
                        const fact = try self.flow.createValue(try self.through(self.flow.typing.bindingType(binding)), false);
                        if (source != .none) {
                            if (try self.executionSource(source, operations.items(.projection)[ordinal], fact)) |projected|
                                try self.join(projected, fact);
                        }
                        try self.seedLocalConstruction(binding, fact);
                        try self.define(binding, fact);
                    }
                },
                .returned => {
                    const source = operations.items(.source)[ordinal];
                    if (source != .none) {
                        const result = self.facts.results.items[0];
                        if (try self.executionSource(source, operations.items(.projection)[ordinal], result)) |projected|
                            try self.join(projected, result);
                    }
                    try self.publishWritebacks();
                },
                .value => {
                    // The checked execution stream emits each environment
                    // field after its own initializer, before the next one.
                    const expression = operations.items(.expression)[ordinal];
                    const ty = try self.through(self.flow.typing.exprType(expression));
                    const destination = self.expressionFact(expression) orelse fresh: {
                        const fact = try self.flow.createValue(ty, false);
                        try self.noteExpression(expression, fact);
                        break :fresh fact;
                    };
                    // Field-name resolution belongs to checked Typing; the
                    // reopened concrete type pool holds layout, not that map.
                    const closure = self.flow.resolution.closures.closureOf(expression);
                    const environment = self.flow.typing.closureOf(closure).environment;
                    const field = self.flow.typing.fieldIndexByName(environment, operations.items(.projection)[ordinal].field).?;
                    const selected: ComponentProjection = .{ .field = @enumFromInt(field) };
                    const prepared = try self.prepareClosureValue(destination);
                    try self.seedCreatorResult(expression, destination);
                    const child = try self.flow.values.project(self.flow, self.flow.values.by_fact.get(destination).?, selected);
                    const source = try self.expr(operations.items(.source)[ordinal]);
                    if (prepared) try self.flow.views.field(self.flow.gpa, destination, selected, source);
                    try self.join(source, self.flow.values.rootFact(child));
                },
                .committed => {
                    const expression = operations.items(.expression)[ordinal];
                    if (self.flow.program.ast.exprTag(expression) == .marked) {
                        _ = try self.iteratorStep(expression);
                    } else if (self.flow.program.ast.exprTag(expression) == .call) {
                        self.alias_inputs = operations.items(.alias_inputs)[ordinal];
                        defer self.alias_inputs = .{ .start = 0, .end = 0 };
                        _ = try self.expr(expression);
                    }
                },
                .held => {},
                else => unreachable,
            }
        }
    }

    fn iteratorStep(self: *RequestBody, head: ExprId) !?FactId {
        const flow = self.flow;
        const site: RepresentationFacts.ProtocolSite = .{ .expression = head, .placement = self.placement, .role = .next };
        if (self.protocol_results.get(site)) |known| return known;
        const selected = self.facts.protocol_calls.get(.{ .expression = head, .role = .next }) orelse return null;
        const ast = &flow.program.ast;
        const operand = ast.withoutGroups(ast.unaryOperand(head));
        const binding = flow.resolution.targetOf(operand);
        // First source-backed route: a resolved local/parameter iterator.
        // Complex projected/borrowed heads retain their existing unknown route.
        if (binding == .none or !self.binding_patterns.contains(binding)) return null;
        const execution = self.execution orelse return null;
        const receiver = try execution.read(binding);
        const result = try flow.createValue(selected.answers, false);
        const changed = try flow.createValue(flow.values.typeOf(flow.values.by_fact.get(receiver).?), false);
        try self.writePlace(head, changed);
        const args = try flow.gpa.dupe(FactId, &.{receiver});
        const writes = flow.gpa.dupe(RequestFlow.Writeback, &.{.{ .parameter = 0, .destination = changed }}) catch |err| {
            flow.gpa.free(args);
            return err;
        };
        try flow.noteCall(.{ .caller = self.owner, .site = .{ .source = head }, .placement = self.placement, .logical = selected.callee, .arguments = args, .result = result, .writebacks = writes, .protocol = .{ .role = .next, .trait = selected.trait, .receiver = selected.receiver, .answers = selected.answers } });
        try self.protocol_results.put(flow.gpa, site, result);
        try self.facts.protocol_calls.put(flow.gpa, site, selected);
        return result;
    }

    fn executionSource(self: *RequestBody, expression: ExprId, projection: @import("../ownership/cfg.zig").Projection, destination: FactId) !?FactId {
        const source = try self.expr(expression);
        // A whole-value operation preserves the existing transport relation.
        // A component operation must establish its own typed source; the
        // containing value is never an approximation of the component.
        const selected: ?FactId = switch (projection) {
            .whole => return source,
            .field => |name| try self.executionField(source, name),
            .payload => |payload| try self.projectExecutionSource(source, .{ .payload = .{ .variant = @enumFromInt(payload.variant), .index = payload.index } }),
            .element, .element_component => walked: {
                const element = try self.executionElement(expression, source) orelse return null;
                break :walked if (projection == .element_component)
                    try self.executionField(element, projection.element_component)
                else
                    element;
            },
            // The retained projection has no represented route in this
            // consumer yet. Leave the checked destination's facts unknown.
            .index, .part => return null,
        };
        const projected = selected orelse return null;
        const flow = self.flow;
        const actual = flow.values.typeOf(flow.values.by_fact.get(projected).?);
        const expected = flow.values.typeOf(flow.values.by_fact.get(destination).?);
        if (RequestValues.ordinaryType(flow, actual) != RequestValues.ordinaryType(flow, expected)) return null;
        return projected;
    }

    fn executionField(self: *RequestBody, source: FactId, name: @import("../support/interner.zig").StringId) !FactId {
        const flow = self.flow;
        const parent = flow.values.by_fact.get(source).?;
        var typing = flow.out.pool.view();
        // Concrete layout and the checker's retained spelling index answer
        // the same canonical field lookup; no pattern/name matcher is added.
        typing.field_name_spellings = flow.typing.field_name_spellings;
        const field = typing.fieldIndexByName(RequestValues.ordinaryType(flow, flow.values.typeOf(parent)), name) orelse
            @panic("compiler defect: checked pattern field has no concrete layout");
        return self.projectExecutionSource(source, .{ .field = @enumFromInt(field) });
    }

    fn executionElement(self: *RequestBody, expression: ExprId, source: FactId) !?FactId {
        const flow = self.flow;
        if (self.protocol_results.get(.{ .expression = expression, .placement = self.placement, .role = .next })) |answer| {
            const parent = flow.values.by_fact.get(answer).?;
            const variant = flow.out.pool.view().successVariantOf(flow.values.typeOf(parent)) orelse return null;
            return try self.projectExecutionSource(answer, .{ .payload = .{ .variant = @enumFromInt(variant), .index = 0 } });
        }
        // Arrays and certified standard collections have an actual element
        // projection. A general Sequence may compute an unrelated item;
        // without its recorded protocol result, there is no such transfer.
        const parent = flow.values.by_fact.get(source).?;
        const ty = RequestValues.ordinaryType(flow, flow.values.typeOf(parent));
        const typing = flow.out.pool.view();
        if (typing.get(ty) != .array and flow.typing.raw_accesses.collectionOf(&typing, ty) == null) return null;
        return try self.projectExecutionSource(source, .element);
    }

    fn projectExecutionSource(self: *RequestBody, source: FactId, selected: ComponentProjection) !FactId {
        const flow = self.flow;
        const parent = flow.values.by_fact.get(source).?;
        const child = try flow.values.project(flow, parent, selected);
        const result = try flow.createValue(flow.values.typeOf(child), false);
        flow.views.select(result, source, selected);
        try self.join(flow.values.rootFact(child), result);
        return result;
    }

    fn define(self: *RequestBody, binding: BindingId, fact: FactId) !void {
        try self.seedBinding(binding, fact);
        if (self.execution) |execution| return execution.define(binding, fact);
        try self.changes.append(self.flow.gpa, .{ .binding = binding, .previous = self.bindings.get(binding) });
        self.stamp += 1;
        try self.bindings.put(self.flow.gpa, binding, .{ .fact = fact, .stamp = self.stamp });
    }

    fn seedBinding(self: *RequestBody, binding: BindingId, fact: FactId) !void {
        const pattern = self.binding_patterns.get(binding) orelse return;
        if (pattern == .ordinary) return;
        const value = self.flow.values.by_fact.get(fact) orelse try self.flow.values.attach(self.flow, fact, try self.through(self.flow.typing.bindingType(binding)));
        try self.flow.values.seed(self.flow, value, pattern, self.owner);
    }

    fn remove(self: *RequestBody, binding: BindingId) !void {
        const previous = self.bindings.get(binding) orelse return;
        try self.changes.append(self.flow.gpa, .{ .binding = binding, .previous = previous });
        _ = self.bindings.remove(binding);
    }

    fn capture(self: *RequestBody, mark: usize) !Deltas {
        var delta: Deltas = .empty;
        errdefer delta.deinit(self.flow.gpa);
        for (self.changes.items[mark..]) |change| {
            const row = try delta.getOrPut(self.flow.gpa, change.binding);
            if (!row.found_existing) row.value_ptr.* = .{ .before = change.previous, .after = self.bindings.get(change.binding) };
        }
        return delta;
    }

    fn restore(self: *RequestBody, mark: usize) !void {
        while (self.changes.items.len > mark) {
            const change = self.changes.pop().?;
            if (change.previous) |previous|
                try self.bindings.put(self.flow.gpa, change.binding, previous)
            else
                _ = self.bindings.remove(change.binding);
        }
    }

    fn recordRead(self: *RequestBody, loop: *Loop, binding: BindingId, initial: Definition, use: FactId) !void {
        if (initial.stamp >= loop.stamp) return;
        const row = try loop.reads.getOrPut(self.flow.gpa, binding);
        if (!row.found_existing) row.value_ptr.* = .{ .initial = initial };
        try row.value_ptr.uses.append(self.flow.gpa, use);
    }

    fn read(self: *RequestBody, binding: BindingId, use: FactId) !void {
        if (binding == .none) return;
        if (self.execution) |execution| return self.join(try execution.read(binding), use);
        const definition = self.bindings.get(binding) orelse return;
        try self.join(definition.fact, use);
        if (self.loops.items.len != 0)
            try self.recordRead(self.loops.items[self.loops.items.len - 1], binding, definition, use);
    }

    fn seedLocalConstruction(self: *RequestBody, binding: BindingId, fact: FactId) !void {
        const pattern = self.binding_patterns.get(binding) orelse return;
        const value = self.flow.values.by_fact.get(fact) orelse return;
        try self.flow.values.seedAt(self.flow, value, pattern, self.owner, .construction);
    }

    /// Actual argument roots and their parameter order are checked call facts.
    /// Index each demanded call once; nested constructions reuse that root row.
    fn constructionCallInput(self: *RequestBody, logical: InstanceId, expression: ExprId, parameter: RepresentationFacts.TypeParameterKey) !RequestPatterns.Id {
        return self.flow.type_uses.patterns.callInput(self.flow.gpa, .{
            .caller = self.owner,
            .logical = logical,
            .expression = expression,
            .placement = self.placement,
            .parameter = parameter,
        });
    }

    fn constructionArgumentPattern(self: *RequestBody, call_expression: ExprId, argument: ExprId) !?RequestPatterns.Id {
        const flow = self.flow;
        const ast = &flow.program.ast;
        const accepted = flow.typing.call_index.callOf(flow.typing, call_expression) orelse return null;
        if (!self.construction_calls.contains(call_expression)) {
            for (accepted.args, 0..) |actual, ordinal| {
                const entry = try self.construction_arguments.getOrPut(flow.gpa, .{ .call = call_expression, .argument = actual });
                if (!entry.found_existing) entry.value_ptr.* = @intCast(ordinal);
            }
            try self.construction_calls.put(flow.gpa, call_expression, {});
        }
        const ordinal = self.construction_arguments.get(.{ .call = call_expression, .argument = argument }) orelse
            @panic("compiler defect: construction argument is not in its accepted call");
        const logical = self.facts.calls.get(call_expression) orelse return null;
        const target = flow.out.builder.instances.items[logical.index()].key;
        const source = sourceBody(ast, flow.resolution, flow.typing, target) orelse return null;
        if (ordinal >= source.params.len) return null;
        const written = RequestTypeUses.bindingReference(flow, source.params[ordinal], source.decl) orelse return null;
        const site: ConstructionSite = .{ .expression = call_expression, .placement = self.placement };
        const scope = self.construction_call_scopes.get(site) orelse build: {
            const parameters = ast.declTypeParams(source.decl);
            const body_parameters = typecheck.bodyParametersOf(ast, flow.resolution, flow.typing, source.decl);
            // Read the same own/Self/implementation substitution layout as
            // BodyParameters.instantiation, with request ports instead of types.
            const own_count = parameters.len + @intFromBool(body_parameters.provided);
            const arguments = try flow.gpa.alloc(RequestPatterns.Id, own_count);
            defer flow.gpa.free(arguments);
            for (arguments, 0..) |*actual, index|
                actual.* = try self.constructionCallInput(logical, call_expression, .{ .owner = source.decl, .ordinal = @intCast(index) });
            const environment = try flow.type_uses.patterns.nominal(flow.gpa, source.decl, arguments);
            const enclosing = if (body_parameters.owner == .none) RequestPatterns.Id.ordinary else enclosing: {
                const self_slot = !body_parameters.provided and target.self_ty != .poison;
                const count = target.impl_args.len + @intFromBool(self_slot);
                const supplied = try flow.gpa.alloc(RequestPatterns.Id, count);
                defer flow.gpa.free(supplied);
                for (supplied, 0..) |*actual, index|
                    actual.* = try self.constructionCallInput(logical, call_expression, .{ .owner = body_parameters.owner, .ordinal = @intCast(index) });
                break :enclosing try flow.type_uses.patterns.nominal(flow.gpa, body_parameters.owner, supplied);
            };
            const value: RequestTypeUses.Scope = .{ .environment = environment, .secondary = enclosing, .logical = try flow.type_uses.bodyScope(flow, logical) };
            try self.construction_call_scopes.put(flow.gpa, site, value);
            break :build value;
        };
        const formal = flow.typing.get(flow.typing.bindingType(source.params[ordinal]));
        if (formal == .parameter and !formal.parameter.length) {
            const owner: types_mod.BoundAdmissionOwner = .{ .parameter = .{ .declaration = DeclId.at(formal.parameter.owner), .ordinal = formal.parameter.index } };
            const receiver = try flow.type_uses.readWithin(flow, written.reference, written.within, scope, self.owner);
            const receiver_type = try flow.type_uses.resolveType(flow, scope.logical, flow.typing.bindingType(source.params[ordinal]));
            const callable_bounds = flow.typing.callableBoundsOn(flow.typing.bindingType(source.params[ordinal]));
            if (callable_bounds.len == 1) if (try flow.type_uses.callableBoundPattern(flow, owner, callable_bounds[0], scope, receiver, receiver_type, self.owner)) |pattern| return pattern;
        }
        const contextual = try flow.type_uses.contextualCallableSources(flow, source.decl, flow.typing.bindingType(source.params[ordinal]));
        if (contextual.signature) |signature| {
            if (!contextual.complete) return null;
            const receiver = try flow.type_uses.readWithin(flow, written.reference, written.within, scope, self.owner);
            const receiver_type = try flow.type_uses.resolveType(flow, scope.logical, flow.typing.bindingType(source.params[ordinal]));
            var patterns: std.ArrayList(RequestPatterns.Id) = .empty;
            defer patterns.deinit(flow.gpa);
            // A concrete written associated callable can carry its own
            // requests in addition to the contextual bound's templates.
            if (flow.type_uses.patterns.callableResult(receiver) != null)
                try patterns.append(flow.gpa, receiver);
            for (contextual.owners) |owner| {
                const pattern = try flow.type_uses.callableBoundPattern(flow, owner, signature, scope, receiver, receiver_type, self.owner) orelse return null;
                try patterns.append(flow.gpa, pattern);
            }
            return flow.type_uses.joinCallablePatterns(flow, patterns.items);
        }
        return try flow.type_uses.readWithin(flow, written.reference, written.within, scope, self.owner);
    }

    /// The checker owns the source of each accepted construction expectation.
    /// Follow that immutable recipe; never reconstruct it from erased types.
    fn constructionPattern(self: *RequestBody, expression: ExprId) !?RequestPatterns.Id {
        const flow = self.flow;
        const Frame = struct { site: ConstructionSite, parent: ExprId, part: types_mod.ConstructionContext.Part };
        var pending: std.ArrayList(Frame) = .empty;
        defer pending.deinit(flow.gpa);
        var current = expression;
        var pattern: ?RequestPatterns.Id = null;
        while (true) {
            const site: ConstructionSite = .{ .expression = current, .placement = self.placement };
            if (self.construction_patterns.get(site)) |known| {
                switch (known) {
                    .pending => @panic("compiler defect: cyclic construction-context recipe"),
                    .unknown => {},
                    .known => |value| pattern = value,
                }
                break;
            }
            try self.construction_patterns.put(flow.gpa, site, .pending);
            const context = flow.typing.constructionContextOf(current) orelse {
                self.construction_patterns.getPtr(site).?.* = .unknown;
                break;
            };
            switch (context) {
                .written => |written| {
                    pattern = try flow.type_uses.read(flow, written.reference, written.within, .ordinary, self.owner);
                    self.construction_patterns.getPtr(site).?.* = .{ .known = pattern.? };
                    break;
                },
                .argument => |argument| {
                    pattern = try self.constructionArgumentPattern(argument.call, argument.argument);
                    self.construction_patterns.getPtr(site).?.* = if (pattern) |known| .{ .known = known } else .unknown;
                    break;
                },
                .component => |component| {
                    const owner_key = flow.out.builder.instances.items[self.owner.index()].key;
                    if (component.part == .callable_result and owner_key.body == .closure and component.construction == flow.typing.closureOf(owner_key.body.closure).expr) {
                        pattern = try flow.type_uses.patterns.creatorResult(flow.gpa, self.owner);
                        self.construction_patterns.getPtr(site).?.* = .{ .known = pattern.? };
                        break;
                    }
                    try pending.append(flow.gpa, .{ .site = site, .parent = component.construction, .part = component.part });
                    current = component.construction;
                },
            }
        }
        while (pending.pop()) |frame| {
            if (pattern) |parent| {
                if (frame.part == .callable_result) {
                    pattern = flow.type_uses.patterns.callableResult(parent);
                } else {
                    const part: ComponentProjection = switch (frame.part) {
                        .field => |ordinal| .{ .field = ordinal },
                        .element => .element,
                        .payload => |payload| .{ .payload = .{ .variant = payload.variant, .index = @intCast(payload.field.index()) } },
                        .callable_result => unreachable,
                    };
                    const ty = try self.through(flow.typing.exprType(frame.parent));
                    pattern = try RequestValues.childPattern(flow, ty, .{ .pattern = parent, .context = self.owner, .kind = .construction }, part) orelse
                        try flow.type_uses.patterns.projected(flow.gpa, parent, ty, part);
                }
            }
            self.construction_patterns.getPtr(frame.site).?.* = if (pattern) |known| .{ .known = known } else .unknown;
        }
        return pattern;
    }

    fn seedConstructionContext(self: *RequestBody, expression: ExprId, fact: FactId) !void {
        const pattern = try self.constructionPattern(expression) orelse return;
        try self.flow.values.seedAt(self.flow, self.flow.values.by_fact.get(fact).?, pattern, self.owner, .construction);
    }

    fn publishWritebacks(self: *RequestBody) !void {
        var exits = self.facts.writebacks.iterator();
        while (exits.next()) |exit| {
            const binding = self.source.inputBinding(exit.key_ptr.parameter);
            if (self.execution) |execution| {
                try self.join(try execution.read(binding), exit.value_ptr.*);
            } else if (self.bindings.get(binding)) |definition| try self.join(definition.fact, exit.value_ptr.*);
        }
    }

    /// The source walk runs a deferred expression at each surviving exit,
    /// with the definitions and representation facts visible at that exit.
    /// Bodies visited through ValueFlow already receive those placements.
    fn schedulesAt(self: *RequestBody, exit: ExprId) std.mem.Allocator.Error!void {
        if (self.execution != null or self.placement != null) return;
        defer self.placement = null;
        for (self.flow.disposals.schedulesAt(exit)) |schedule| {
            self.placement = .{ .schedule = schedule, .exit = exit };
            _ = try self.expr(schedule);
        }
    }

    fn block(self: *RequestBody, id: ExprId, result: FactId) !void {
        const ast = &self.flow.program.ast;
        const block_node = ast.blockOf(id);
        var locals: std.ArrayList(BindingId) = .empty;
        defer locals.deinit(self.flow.gpa);
        var continues = true;
        for (ast.blockStmts(block_node)) |statement| {
            const tag = ast.stmtTag(statement);
            if (tag == .defer_stmt or tag == .defer_release) continue;
            const data = ast.stmtData(statement);
            if (data.init == .none) continue;
            const value = try self.expr(data.init);
            if (tag == .let_decl) {
                const binding = self.flow.resolution.bindingOf(statement);
                const pattern = try self.flow.type_uses.bindingPattern(self.flow, binding, self.source.decl, self.owner);
                const definition = try self.flow.createValue(try self.through(self.flow.typing.exprType(data.init)), false);
                try self.join(value, definition);
                try self.binding_patterns.put(self.flow.gpa, binding, pattern);
                try self.seedLocalConstruction(binding, definition);
                try self.define(binding, definition);
                try locals.append(self.flow.gpa, binding);
            }
            if (try self.through(self.flow.typing.exprType(data.init)) == .never) {
                continues = false;
                break;
            }
        }
        if (continues) {
            const value = try self.expr(block_node.tail);
            try self.schedulesAt(id);
            try self.join(value, result);
        }
        for (locals.items) |binding| {
            try self.remove(binding);
            _ = self.binding_patterns.remove(binding);
        }
    }

    fn conditional(self: *RequestBody, id: ExprId, result: FactId) !void {
        const ast = &self.flow.program.ast;
        const conditional_node = ast.conditional(id);
        _ = try self.expr(conditional_node.cond);
        const mark = self.changes.items.len;
        const left = try self.expr(conditional_node.then);
        const left_continues = try self.through(self.flow.typing.exprType(conditional_node.then)) != .never;
        var left_changes = try self.capture(mark);
        defer left_changes.deinit(self.flow.gpa);
        try self.restore(mark);
        const right = try self.expr(conditional_node.otherwise);
        const right_continues = conditional_node.otherwise == .none or try self.through(self.flow.typing.exprType(conditional_node.otherwise)) != .never;
        var right_changes = try self.capture(mark);
        defer right_changes.deinit(self.flow.gpa);
        try self.restore(mark);
        {
            if (left_continues) try self.join(left, result);
            if (right_continues) try self.join(right, result);
        }
        var changed: std.AutoHashMapUnmanaged(BindingId, void) = .empty;
        defer changed.deinit(self.flow.gpa);
        var a = left_changes.keyIterator();
        while (a.next()) |binding| try changed.put(self.flow.gpa, binding.*, {});
        var b = right_changes.keyIterator();
        while (b.next()) |binding| try changed.put(self.flow.gpa, binding.*, {});
        var keys = changed.keyIterator();
        while (keys.next()) |binding| {
            const initial = self.bindings.get(binding.*) orelse continue;
            if (!left_continues and !right_continues) continue;
            const joined = try self.flow.graph().add(false);
            if (left_continues) {
                const definition = if (left_changes.get(binding.*)) |change| change.after orelse initial else initial;
                try self.join(definition.fact, joined);
            }
            if (right_continues) {
                const definition = if (right_changes.get(binding.*)) |change| change.after orelse initial else initial;
                try self.join(definition.fact, joined);
            }
            try self.define(binding.*, joined);
        }
    }

    fn loopBody(self: *RequestBody, condition: ExprId, body: ExprId, result: FactId, unconditional: bool) !void {
        const gpa = self.flow.gpa;
        var loop: Loop = .{ .mark = self.changes.items.len, .stamp = self.stamp + 1, .result = result };
        defer loop.deinit(gpa);
        try self.loops.append(gpa, &loop);
        var stacked = true;
        defer if (stacked) {
            _ = self.loops.pop();
        };
        if (condition != .none) _ = try self.expr(condition);
        _ = try self.expr(body);
        if (try self.through(self.flow.typing.exprType(body)) != .never) {
            const delta = try self.capture(loop.mark);
            loop.backedges.append(gpa, delta) catch |err| {
                var owned = delta;
                owned.deinit(gpa);
                return err;
            };
        }
        try self.restore(loop.mark);
        _ = self.loops.pop();
        stacked = false;
        var changed: std.AutoHashMapUnmanaged(BindingId, void) = .empty;
        defer changed.deinit(gpa);
        for (loop.backedges.items) |edge| {
            var keys = edge.keyIterator();
            while (keys.next()) |binding| try changed.put(gpa, binding.*, {});
        }
        for (loop.exits.items) |edge| {
            var keys = edge.keyIterator();
            while (keys.next()) |binding| try changed.put(gpa, binding.*, {});
        }
        var headers: std.AutoHashMapUnmanaged(BindingId, FactId) = .empty;
        defer headers.deinit(gpa);
        var keys = changed.keyIterator();
        while (keys.next()) |binding| {
            const initial = self.bindings.get(binding.*) orelse continue;
            const header = try self.flow.graph().add(false);
            try self.join(initial.fact, header);
            for (loop.backedges.items) |edge| {
                const definition = if (edge.get(binding.*)) |change| change.after orelse initial else initial;
                if (definition.stamp >= loop.stamp) try self.join(definition.fact, header);
            }
            if (loop.reads.get(binding.*)) |reads| for (reads.uses.items) |use| try self.join(header, use);
            try headers.put(gpa, binding.*, header);
            if (self.loops.items.len != 0)
                try self.recordRead(self.loops.items[self.loops.items.len - 1], binding.*, initial, header);
            const exit = try self.flow.graph().add(false);
            if (!unconditional) try self.join(header, exit);
            for (loop.exits.items) |edge| {
                const definition = if (edge.get(binding.*)) |change| change.after orelse initial else initial;
                try self.join(if (definition.stamp < loop.stamp) header else definition.fact, exit);
            }
            try self.define(binding.*, exit);
        }
        // A read-only nested loop needs no local phi. Its entry reads still
        // depend on the surrounding loop's header, through this sparse list.
        if (self.loops.items.len != 0) {
            const outer = self.loops.items[self.loops.items.len - 1];
            var reads = loop.reads.iterator();
            while (reads.next()) |row| {
                if (headers.contains(row.key_ptr.*)) continue;
                for (row.value_ptr.uses.items) |use| try self.recordRead(outer, row.key_ptr.*, row.value_ptr.initial, use);
            }
        }
    }

    fn through(self: *RequestBody, ty: TypeId) !TypeId {
        return self.instance.through(&self.flow.out.pool, ty);
    }

    fn isArray(self: *RequestBody, ty: TypeId) bool {
        const view = self.flow.out.pool.view();
        return carriesArray(&view, ty);
    }

    fn join(self: *RequestBody, source: FactId, destination: FactId) !void {
        try self.flow.transport(source, destination);
    }

    fn writeRoot(self: *RequestBody, binding: BindingId, source: FactId, weak: bool) !void {
        const flow = self.flow;
        const ty = try self.through(flow.typing.bindingType(binding));
        const replacement = try flow.createValue(ty, false);
        if (weak) {
            if (self.execution) |execution| {
                try self.join(try execution.read(binding), replacement);
            } else if (self.bindings.get(binding)) |previous| try self.join(previous.fact, replacement);
        }
        try self.join(source, replacement);
        if (self.execution) |execution| {
            if (laneScalar(ty) or self.isArray(ty)) try execution.connectGuard(replacement);
        }
        try self.define(binding, replacement);
    }

    fn writePlace(self: *RequestBody, expression: ExprId, source: FactId) !void {
        const flow = self.flow;
        const ast = &flow.program.ast;
        var path: std.ArrayList(ComponentProjection) = .empty;
        defer path.deinit(flow.gpa);
        var at = expression;
        const binding: BindingId = root: while (at != .none) switch (ast.exprTag(at)) {
            .field => {
                if (flow.typing.placeProjection(at)) |projection| if (projection.column) return;
                const selected = flow.typing.fieldSelection(ast.exprMain(at)) orelse return;
                try path.append(flow.gpa, .{ .field = selected.field });
                at = ast.unaryOperand(at);
            },
            .index => {
                const receiver = ast.binary(at).lhs;
                const ty = try self.through(flow.typing.exprType(receiver));
                const aggregate = flow.out.pool.get(RequestValues.ordinaryType(flow, ty));
                if (aggregate != .array or !laneScalar(aggregate.array.element)) return;
                try path.append(flow.gpa, .element);
                at = receiver;
            },
            .marked, .grouped, .dereference => at = ast.unaryOperand(at),
            .name_ref, .param_argument => break :root flow.resolution.targetOf(at),
            else => return,
        } else return;
        if (path.items.len == 0) {
            return self.writeRoot(binding, source, false);
        }
        const previous = if (self.execution) |execution|
            try execution.read(binding)
        else if (self.bindings.get(binding)) |old|
            old.fact
        else
            return;
        const original = flow.values.by_fact.get(previous) orelse return;
        var parents: std.ArrayList(RequestValues.ValueId) = .empty;
        defer parents.deinit(flow.gpa);
        var current = original;
        var step = path.items.len;
        while (step != 0) {
            step -= 1;
            try parents.append(flow.gpa, current);
            current = try flow.values.project(flow, current, path.items[step]);
        }
        var changed = flow.values.by_fact.get(source) orelse return;
        var depth = parents.items.len;
        while (depth != 0) {
            depth -= 1;
            const parent = parents.items[depth];
            const key = path.items[path.items.len - 1 - depth];
            const replacement = try flow.values.add(flow, flow.values.typeOf(parent), false);
            if (key == .element) {
                // An indexed write changes one cell. The other cells retain
                // their request and the stored scalar contributes its provenance.
                try flow.values.transport(flow, parent, replacement);
                try flow.graph().connect(flow.values.rootFact(changed), flow.values.rootFact(replacement));
                if (self.execution) |execution| try execution.connectGuard(flow.values.rootFact(replacement));
            } else {
                try flow.values.linkBlocked(flow, parent, replacement, true, key);
                const child = try flow.values.project(flow, replacement, key);
                try flow.values.transport(flow, changed, child);
            }
            changed = replacement;
        }
        try self.define(binding, flow.values.rootFact(changed));
    }

    /// Taking an address fixes a compile-time target but supplies no runtime
    /// argument facts. Ordinary virtual formals close only that target's type
    /// ports; a later opaque invocation keeps its existing ABI boundary.
    /// A certified runtime receipt can later bind its separate kept-body port.
    fn functionValue(self: *RequestBody, id: ExprId) !void {
        const flow = self.flow;
        const logical = self.facts.calls.get(id) orelse
            @panic("compiler defect: declared function value has no discovered target");
        if (self.placement) |site| {
            try self.placed_calls.put(flow.gpa, id, {});
            // A compiler-provided body has no authored request equations,
            // but its exact executed placement still owns a selected target.
            // Authored bodies refine this seed during materialization below.
            try self.facts.placed_calls.put(flow.gpa, .{ .expression = id, .placement = site }, logical);
        } else try self.unplaced_calls.put(flow.gpa, id, {});
        const target_key = flow.out.builder.instances.items[logical.index()].key;
        const source = sourceBody(&flow.program.ast, flow.resolution, flow.typing, target_key) orelse return;
        if (source.body == .none) return;
        const scope = try flow.type_uses.bodyScope(flow, logical);
        const arguments = try flow.gpa.alloc(FactId, source.inputCount());
        var handed_off = false;
        errdefer if (!handed_off) flow.gpa.free(arguments);
        // Use the selected body's canonical formals, independent of any
        // compatible callable conversion at the address-taking expression.
        for (arguments, 0..) |*argument, ordinal| {
            const ty = try flow.type_uses.resolveType(flow, scope, flow.typing.bindingType(source.inputBinding(ordinal)));
            argument.* = try flow.createValue(ty, false);
        }
        var creator_result: ?FactId = null;
        var environment: ?FactId = null;
        if (target_key.body == .closure) {
            const answer = try flow.type_uses.resolveType(flow, scope, source.returns);
            const root = flow.values.by_fact.get(self.expressionFact(id).?).?;
            const expected = flow.values.childMap(root).get(.creator_result) orelse try flow.values.add(flow, answer, false);
            creator_result = flow.values.rootFact(expected);
            const written_closure = flow.typing.call_index.functionValueOf(flow.typing, id).?.closure_type;
            const closure_type = try self.through(written_closure);
            environment = try flow.createValue(closure_type, false);
            _ = try self.prepareClosureValue(environment.?);
        }
        const writes = try flow.gpa.alloc(RequestFlow.Writeback, 0);
        // noteCall owns the run at entry, including append failure.
        handed_off = true;
        try flow.noteCall(.{ .caller = self.owner, .site = .{ .source = id }, .placement = self.placement, .logical = logical, .arguments = arguments, .result = null, .writebacks = writes, .creator_result = creator_result, .closed_environment = environment });
    }

    fn expr(self: *RequestBody, id: ExprId) std.mem.Allocator.Error!FactId {
        const flow = self.flow;
        const ast = &flow.program.ast;
        if (id == .none) return flow.graph().add(false);
        if (self.expressionFact(id)) |known| return known;
        const ty = try self.through(flow.typing.exprType(id));
        const result = try flow.createValue(ty, false);
        try self.noteExpression(id, result);
        if (flow.typing.constructionType(id) != .poison) try self.seedConstructionContext(id, result);
        // Checking already classified a function address, including its
        // generic application syntax. Preserve runtime capture-source visits,
        // but never reinterpret written type arguments as array indices.
        if (flow.typing.call_index.functionValueOf(flow.typing, id)) |value| {
            flow.views.physicalRecipe(result, .computation);
            if (ast.exprTag(id) == .lambda) try self.captureSources(id);
            if (value.target == .declared or value.target == .closure) try self.functionValue(id);
            return result;
        }
        // Executed control values are joined by ValueFlow events; their
        // source structure must not run a second statement/CFG interpreter.
        if (self.execution != null) switch (ast.exprTag(id)) {
            .block, .conditional, .while_, .loop_, .return_, .break_, .continue_, .for_, .for_read, .for_inout, .match_, .match_read, .unwrap_else, .assign => return result,
            else => {},
        };
        const array = self.isArray(ty);
        switch (ast.exprTag(id)) {
            .int_literal, .float_literal, .bool_literal, .unit_literal, .str_literal, .embed, .embed_bytes => flow.views.ordinary(result),
            .variant_ref => if (types_mod.variantOrdinalOf(&flow.resolution.variant_ordinals, &flow.typing.variant_uses, id)) |ordinal| {
                flow.views.physicalRecipe(result, .computation);
                flow.views.physicalVariant(result, @enumFromInt(ordinal));
            },
            .name_ref, .param_argument => try self.read(flow.resolution.targetOf(id), result),
            .block => try self.block(id, result),
            .call => try self.call(id, result, array),
            .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem, .logical_and, .logical_or, .eq, .ne, .lt, .le, .gt, .ge, .index => {
                const pair = ast.binary(id);
                const left = try self.expr(pair.lhs);
                const right = try self.expr(pair.rhs);
                if (ast.exprTag(id) != .index) flow.views.physicalRecipe(result, .computation);
                if (ast.exprTag(id) == .index) {
                    const left_type = try self.through(flow.typing.exprType(pair.lhs));
                    if (flow.typing.call_index.projectionOf(flow.typing, id) == null and flow.out.pool.get(RequestValues.ordinaryType(flow, left_type)) == .array) {
                        flow.views.select(result, left, .element);
                        if (laneScalar(ty)) try flow.graph().connect(left, result);
                    } else {
                        flow.views.unsupported(result);
                    }
                    if (laneScalar(ty) and RequestValues.checkedViewElement(flow, RequestValues.ordinaryType(flow, left_type)) != null)
                        try flow.graph().connect(left, result);
                    if (flow.values.by_fact.get(left)) |receiver| {
                        const selected = if (flow.typing.call_index.projectionOf(flow.typing, id)) |found|
                            try self.projectedValue(receiver, found)
                        else
                            try flow.values.project(flow, receiver, .element);
                        try self.join(flow.values.rootFact(selected), result);
                    }
                }
                if (array) {
                    try self.join(left, result);
                    try self.join(right, result);
                } else if (ast.exprTag(id) != .index and laneScalar(ty)) {
                    try flow.graph().connect(left, result);
                    try flow.graph().connect(right, result);
                }
            },
            .assign, .add_assign, .sub_assign, .mul_assign, .div_assign, .rem_assign => {
                const pair = ast.binary(id);
                const left = try self.expr(pair.lhs);
                const right = try self.expr(pair.rhs);
                // Assignment expressions are Unit, but compound operation
                // selection belongs to this source site and uses its operands.
                const destination = try self.through(flow.typing.exprType(pair.lhs));
                if (self.isArray(destination)) {
                    flow.views.operation(result);
                    if (ast.exprTag(id) != .assign) try self.join(left, result);
                    try self.join(right, result);
                }
                if (ast.exprTag(id) == .assign) {
                    try self.writePlace(pair.lhs, right);
                } else if (self.isArray(destination)) {
                    const replacement = try flow.createValue(destination, false);
                    try flow.graph().connect(result, replacement);
                    try self.writePlace(pair.lhs, replacement);
                }
            },
            .conditional => try self.conditional(id, result),
            .while_ => {
                const loop = ast.binary(id);
                try self.loopBody(loop.lhs, loop.rhs, result, false);
            },
            .loop_ => try self.loopBody(.none, ast.unaryOperand(id), result, true),
            .return_ => {
                const value = try self.expr(ast.unaryOperand(id));
                if (self.facts.results.items.len != 0) try self.join(value, self.facts.results.items[0]);
                try self.schedulesAt(id);
                try self.publishWritebacks();
            },
            .borrow => {
                const value = try self.expr(ast.unaryOperand(id));
                var origin: ?RequestViewGraph.Origin = null;
                if (flow.view_site) |site| if (site.expression == id) {
                    const retained = &flow.disposals.value_flow;
                    const known = switch (site.site) {
                        .event => |at| retained.valueOriginsOf(at),
                        .operation => |at| retained.operationValueOriginsOf(at),
                    };
                    if (known) |set| origin = .{ .site = site.site, .set = set };
                };
                const observed_type = try self.through(flow.typing.exprType(ast.unaryOperand(id)));
                const target = if (origin) |known| try self.originView(known.set, observed_type) else null;
                try flow.views.borrowTarget(flow.gpa, result, value, target, origin);
                try self.join(value, result);
            },
            .grouped, .bit_not, .negate, .not, .marked, .dereference, .copy_, .panic, .from_end => {
                switch (ast.exprTag(id)) {
                    .grouped, .copy_ => {},
                    .marked => flow.views.physicalRecipe(result, .observation),
                    else => flow.views.physicalRecipe(result, .computation),
                }
                const value = try self.expr(ast.unaryOperand(id));
                try self.join(value, result);
                if (ast.exprTag(id) == .try_) {
                    const mark = self.changes.items.len;
                    try self.schedulesAt(id);
                    // The deferred writes on failure do not reach success.
                    try self.restore(mark);
                }
            },
            .try_ => {
                const operand = try self.expr(ast.unaryOperand(id));
                const value = flow.values.by_fact.get(operand).?;
                const carrier = RequestValues.ordinaryType(flow, flow.values.typeOf(value));
                if (flow.out.pool.view().successVariantOf(carrier)) |variant| {
                    const success: ComponentProjection = .{ .payload = .{ .variant = @enumFromInt(variant), .index = 0 } };
                    try self.join(try self.projectExecutionSource(operand, success), result);
                }
                const mark = self.changes.items.len;
                try self.schedulesAt(id);
                // The deferred writes on failure do not reach success.
                try self.restore(mark);
            },
            .field => {
                const receiver = try self.expr(ast.unaryOperand(id));
                if (flow.typing.placeProjection(id)) |projection| if (projection.column) {
                    // A contiguous column starts with ordinary execution intent.
                    // A record-field component selects a member of one row.
                    flow.views.ordinary(result);
                    return result;
                };
                if (flow.typing.fieldSelection(ast.exprMain(id))) |selection| {
                    flow.views.select(result, receiver, .{ .field = selection.field });
                    if (flow.values.by_fact.get(receiver)) |parent_value| {
                        const child = try flow.values.project(flow, parent_value, .{ .field = selection.field });
                        try self.join(flow.values.rootFact(child), result);
                    }
                }
            },
            .tuple_literal => {
                flow.views.product(result);
                for (ast.call(id).args, 0..) |part, ordinal| {
                    const source = try self.expr(part);
                    try flow.views.field(flow.gpa, result, .{ .field = @enumFromInt(ordinal) }, source);
                    const child = try flow.values.project(flow, flow.values.by_fact.get(result).?, .{ .field = @enumFromInt(ordinal) });
                    try self.join(source, flow.values.rootFact(child));
                }
            },
            .array_literal => {
                flow.views.ordinary(result);
                for (ast.call(id).args) |part| _ = try self.expr(part);
            },
            .struct_literal => {
                flow.views.product(result);
                const parts = ast.call(id).args;
                const parent = flow.values.by_fact.get(result).?;
                var given: std.AutoHashMapUnmanaged(types_mod.FieldOrdinal, void) = .empty;
                defer given.deinit(flow.gpa);
                var at: usize = 0;
                while (at + 1 < parts.len) : (at += 2) {
                    const source = try self.expr(parts[at + 1]);
                    const name = ast.tokenText(ast.exprMain(parts[at]));
                    const selected = flow.out.pool.view().lookupField(ty, name) orelse continue;
                    const ordinal: types_mod.FieldOrdinal = @enumFromInt(selected.index);
                    try given.put(flow.gpa, ordinal, {});
                    try flow.views.field(flow.gpa, result, .{ .field = ordinal }, source);
                    const child = try flow.values.project(flow, parent, .{ .field = ordinal });
                    try self.join(source, flow.values.rootFact(child));
                }
                if (ast.structLiteralBase(id)) |base| {
                    const source = try self.expr(base);
                    if (flow.values.by_fact.get(source)) |base_value| {
                        // A record update copies its remaining physical fields;
                        // the metadata work is sized by this record's fields.
                        const count = flow.out.pool.view().fieldCount(ty);
                        for (0..count) |index| {
                            const ordinal: types_mod.FieldOrdinal = @enumFromInt(index);
                            if (given.contains(ordinal)) continue;
                            const from = try flow.values.project(flow, base_value, .{ .field = ordinal });
                            const to = try flow.values.project(flow, parent, .{ .field = ordinal });
                            try self.join(flow.values.rootFact(from), flow.values.rootFact(to));
                        }
                    }
                }
            },
            .lambda => try self.captureSources(id),
            .for_, .for_read, .for_inout => {
                const loop = ast.call(id);
                _ = try self.expr(loop.callee);
                if (loop.args.len > 1) try self.loopBody(.none, loop.args[1], result, false);
            },
            .break_, .continue_ => {
                const value = if (ast.exprTag(id) == .break_) try self.expr(ast.unaryOperand(id)) else null;
                try self.schedulesAt(id);
                if (self.loops.items.len != 0) {
                    const loop = self.loops.items[self.loops.items.len - 1];
                    if (ast.exprTag(id) == .break_) {
                        if (loop.result) |destination| if (value) |source| try self.join(source, destination);
                        const delta = try self.capture(loop.mark);
                        loop.exits.append(flow.gpa, delta) catch |err| {
                            var owned = delta;
                            owned.deinit(flow.gpa);
                            return err;
                        };
                    } else {
                        const delta = try self.capture(loop.mark);
                        loop.backedges.append(flow.gpa, delta) catch |err| {
                            var owned = delta;
                            owned.deinit(flow.gpa);
                            return err;
                        };
                    }
                }
            },
            .range => {
                const range = ast.rangeEnds(id);
                _ = try self.expr(range.lhs);
                _ = try self.expr(range.rhs);
            },
            .match_, .match_read => {
                const match = ast.call(id);
                _ = try self.expr(match.callee);
                var at: usize = 1;
                while (at < match.args.len) : (at += 2) {
                    const arm = try self.expr(match.args[at]);
                    if (array) try self.join(arm, result);
                }
            },
            .unwrap_else => {
                const unwrap = ast.unwrapElse(id);
                const value = try self.expr(unwrap.operand);
                const alternative = try self.expr(unwrap.body);
                if (array) {
                    try self.join(value, result);
                    try self.join(alternative, result);
                }
            },
            .panic_at => {
                const operands = ast.binary(id);
                _ = try self.expr(operands.lhs);
                _ = try self.expr(operands.rhs);
            },
            .interp => for (ast.interpolation(id).pieces) |piece| {
                _ = try self.expr(piece);
            },
            else => {},
        }
        return result;
    }

    fn originView(self: *RequestBody, origins: @import("../ownership/cfg.zig").AliasRoutes.SetId, expected: TypeId) !?RequestViewGraph.Id {
        const execution = self.execution orelse return null;
        const flow = self.flow;
        const aliases = &flow.disposals.value_flow.aliases;
        var targets: std.AutoHashMapUnmanaged(RequestViewGraph.Id, void) = .empty;
        defer targets.deinit(flow.gpa);
        for (aliases.factsOf(origins)) |route| {
            // Other carriers describe dependencies inside the observed value,
            // rather than an alternative to this observation's root target.
            if (route.carrier != .root) continue;
            if (route.origin.root == .none or route.origin.temporary != .none or route.invalid != .none or route.ambient or route.exclusions != .empty) return null;
            const binding = route.origin.root;
            if (!self.binding_patterns.contains(binding)) return null;
            if (route.symbolic and (!route.origin.external or switch (flow.resolution.kindOf(binding)) {
                .parameter, .capture => false,
                else => true,
            })) return null;
            const definition = try execution.read(binding);
            var target = flow.views.by_fact.get(definition) orelse return null;
            var source_type = flow.typing.bindingType(binding);
            var remaining = route.origin.path;
            while (remaining != .root) {
                const part = aliases.pathAt(remaining);
                remaining = part.tail;
                switch (part.step) {
                    .field => |name| {
                        while (flow.typing.get(source_type) == .borrow) source_type = flow.typing.get(source_type).borrow.referent;
                        const field = flow.typing.fieldIndexByName(source_type, name) orelse return null;
                        source_type = flow.typing.fieldType(source_type, field);
                        target = try flow.views.projected(flow.gpa, target, .{ .field = @enumFromInt(field) }, try self.through(source_type));
                    },
                    .payload => |payload| {
                        while (flow.typing.get(source_type) == .borrow) source_type = flow.typing.get(source_type).borrow.referent;
                        source_type = flow.typing.variantFieldType(source_type, @intFromEnum(payload.variant), payload.index);
                        target = try flow.views.projected(flow.gpa, target, .{ .payload = .{ .variant = payload.variant, .index = payload.index } }, try self.through(source_type));
                    },
                    .observed => {
                        if (flow.typing.get(source_type) != .borrow) return null;
                        source_type = flow.typing.get(source_type).borrow.referent;
                    },
                    else => return null,
                }
            }
            if (try self.through(source_type) != expected) return null;
            try targets.put(flow.gpa, target, {});
        }
        if (targets.count() == 0) return null;
        const choices = try flow.gpa.alloc(RequestViewGraph.Id, targets.count());
        defer flow.gpa.free(choices);
        var keys = targets.keyIterator();
        var index: usize = 0;
        while (keys.next()) |key| : (index += 1) choices[index] = key.*;
        return try flow.views.alternatives(flow.gpa, self.owner, expected, choices);
    }

    /// Both retained field events and the fallback expression consumer use
    /// this one metadata initializer. It never reevaluates capture sources.
    fn prepareClosureValue(self: *RequestBody, root: FactId) !bool {
        const flow = self.flow;
        const value = flow.values.by_fact.get(root).?;
        const closure_type = RequestValues.ordinaryType(flow, flow.values.typeOf(value));
        if (flow.out.pool.get(closure_type) != .closure) return false;
        const view = flow.views.by_fact.get(root).?;
        if (flow.views.nodes.items(.kind)[view.index()] == .product) return true;
        flow.views.product(root);
        const closure = flow.out.pool.get(closure_type).closure;
        const count = ClosedClosureArguments.count(&flow.out.pool.view(), closure);
        for (0..count) |ordinal| {
            const argument = ClosedClosureArguments.at(&flow.out.pool.view(), closure, ordinal).?;
            switch (flow.out.pool.get(RequestValues.ordinaryType(flow, argument.ty))) {
                .array, .struct_, .enum_, .closure => {},
                else => continue,
            }
            const selected: ComponentProjection = .{ .type_argument = std.math.cast(u32, ordinal) orelse return error.OutOfMemory };
            const supplied = try flow.createValue(argument.ty, false);
            const pattern = try flow.type_uses.patterns.parameter(flow.gpa, argument.parameter);
            try flow.values.seed(flow, flow.values.by_fact.get(supplied).?, pattern, self.owner);
            const destination = try flow.values.project(flow, value, selected);
            try flow.views.field(flow.gpa, root, selected, supplied);
            try self.join(supplied, flow.values.rootFact(destination));
        }
        return true;
    }

    fn seedCreatorResult(self: *RequestBody, id: ExprId, root: FactId) !void {
        const flow = self.flow;
        const site: ConstructionSite = .{ .expression = id, .placement = self.placement };
        if ((try self.creator_seeded.getOrPut(flow.gpa, site)).found_existing) return;
        const value = flow.values.by_fact.get(root).?;
        const parent_type = RequestValues.ordinaryType(flow, flow.values.typeOf(value));
        const expected = try self.constructionPattern(id) orelse return;
        const pattern = flow.type_uses.patterns.callableResult(expected) orelse return;
        // A closure used only for its environment need not have a reachable
        // body signature. Prepare the canonical signature only when its
        // accepted construction context demands the result channel.
        if (flow.out.pool.get(parent_type) == .closure) try flow.out.pool.prepareClosureBodySignature(parent_type);
        const answer = requestCreatorResult(&flow.out.pool, parent_type) orelse return;
        const supplied = try flow.createValue(answer, false);
        if (pattern == .ordinary) flow.views.ordinary(supplied);
        try flow.values.seedAt(flow, flow.values.by_fact.get(supplied).?, pattern, self.owner, .construction);
        const destination = try flow.values.project(flow, value, .creator_result);
        try flow.values.transport(flow, flow.values.by_fact.get(supplied).?, destination);
        if (flow.out.pool.get(parent_type) == .callable) flow.views.product(root);
        try flow.views.field(flow.gpa, root, .creator_result, supplied);
    }

    fn captureSources(self: *RequestBody, id: ExprId) std.mem.Allocator.Error!void {
        const flow = self.flow;
        const root = self.expressionFact(id) orelse return;
        const value = flow.values.by_fact.get(root).?;
        const has_environment = try self.prepareClosureValue(root);
        try self.seedCreatorResult(id, root);
        for (flow.program.ast.lambda(id).captures, 0..) |captured, ordinal| {
            const source = try self.expr(captured.source);
            if (!has_environment) continue;
            const selected: ComponentProjection = .{ .field = @enumFromInt(ordinal) };
            const destination = try flow.values.project(flow, value, selected);
            try flow.views.field(flow.gpa, root, selected, source);
            try self.join(source, flow.values.rootFact(destination));
        }
    }

    const CaptureCertainty = struct {
        complete: bool = true,
        targets: usize = 0,

        fn consider(self: *CaptureCertainty, route: @import("../ownership/cfg.zig").AliasRoutes.Fact, same_loan: bool, duplicate: bool) bool {
            if (!same_loan or route.origin.root == .none or route.origin.path != .root or route.origin.external or route.origin.temporary != .none or route.invalid != .none or route.ambient or route.symbolic or route.exclusions != .empty) {
                self.complete = false;
                return false;
            }
            if (!duplicate) self.targets += 1;
            return true;
        }

        fn strong(self: CaptureCertainty, unattributed: bool) bool {
            return self.complete and !unattributed and self.targets == 1;
        }
    };

    fn captureWritebacks(self: *RequestBody, source: SourceBody, destinations: []const ?FactId) !void {
        const flow = self.flow;
        const aliases = &flow.disposals.value_flow.aliases;
        const StringId = @import("../support/interner.zig").StringId;
        const Target = struct { capture: usize, root: BindingId };
        var names: std.AutoHashMapUnmanaged(StringId, usize) = .empty;
        defer names.deinit(flow.gpa);
        for (source.captures, 0..) |captured_input, ordinal| {
            const name = flow.program.ast.tokenName(flow.resolution.captureNameToken(captured_input.binding));
            try names.put(flow.gpa, name, ordinal);
        }
        var targets: std.AutoHashMapUnmanaged(Target, void) = .empty;
        defer targets.deinit(flow.gpa);
        const certainty = try flow.gpa.alloc(CaptureCertainty, source.captures.len);
        defer flow.gpa.free(certainty);
        @memset(certainty, .{});
        var unattributed = false;
        for (aliases.callInput(self.alias_inputs, .callee)) |route| {
            if (route.carrier == .root) {
                unattributed = true;
                continue;
            }
            const carrier = aliases.pathAt(route.carrier);
            if (carrier.step != .field) {
                unattributed = true;
                continue;
            }
            const ordinal = names.get(carrier.step.field) orelse {
                unattributed = true;
                continue;
            };
            if (destinations[ordinal] == null) continue;
            if (carrier.tail != .root) {
                certainty[ordinal].complete = false;
                continue;
            }
            const target: Target = .{ .capture = ordinal, .root = route.origin.root };
            if (!certainty[ordinal].consider(route, route.origin.lent == source.captures[ordinal].source, targets.contains(target))) continue;
            try targets.put(flow.gpa, target, {});
        }
        var target = targets.keyIterator();
        while (target.next()) |entry| try self.writeRoot(entry.root, destinations[entry.capture].?, !certainty[entry.capture].strong(unattributed));
    }

    /// Reads only the checked structural projection. Runtime site operands
    /// have already been consumed in ValueFlow order. This maps the selected
    /// field/owned-storage element to metadata without changing its address.
    fn projectedValue(self: *RequestBody, receiver: RequestValues.ValueId, expansion: types_mod.Expansion) !RequestValues.ValueId {
        const flow = self.flow;
        const ast = &flow.program.ast;
        const Task = union(enum) {
            route: struct { found: types_mod.Expansion, instance: types_mod.Instantiation },
            path: struct { expression: ExprId, receiver: BindingId, instance: types_mod.Instantiation },
            step: ComponentProjection,
        };
        var scratch = std.heap.ArenaAllocator.init(flow.gpa);
        defer scratch.deinit();
        const arena = scratch.allocator();
        var tasks: std.ArrayList(Task) = .empty;
        try tasks.append(arena, .{ .route = .{ .found = expansion, .instance = self.instance } });
        var value = receiver;
        while (tasks.pop()) |task| switch (task) {
            .step => |step| value = try flow.values.project(flow, value, step),
            .route => |route| {
                const found = route.found;
                const receiver_type = RequestValues.ordinaryType(flow, flow.values.typeOf(value));
                if (found.delegation) |delegation| {
                    const selected = try delegatedRoute(arena, &flow.out.pool, flow.typing, route.instance, found, delegation, receiver_type);
                    if (selected.backing) |backing| try tasks.append(arena, .{ .route = .{ .found = backing, .instance = route.instance } }) else try tasks.append(arena, .{ .step = .element });
                    if (delegation.field) |field| value = try flow.values.project(flow, value, .{ .field = @enumFromInt(field) });
                    continue;
                }
                const bound = try arena.alloc(TypeId, found.impl_args.len);
                for (found.impl_args, bound) |written, *settled| settled.* = try route.instance.through(&flow.out.pool, written);
                const instance = try typecheck.bodyParametersOf(ast, flow.resolution, flow.typing, found.member).splicedAt(arena, found.member, receiver_type, bound);
                try tasks.append(arena, .{ .path = .{ .expression = found.path, .receiver = .at(found.receiver), .instance = instance } });
            },
            .path => |path| switch (ast.exprTag(path.expression)) {
                .name_ref, .param_argument => std.debug.assert(flow.resolution.targetOf(path.expression) == path.receiver),
                .grouped, .marked, .dereference, .borrow => try tasks.append(arena, .{ .path = .{ .expression = ast.unaryOperand(path.expression), .receiver = path.receiver, .instance = path.instance } }),
                .field => {
                    const selection = flow.typing.fieldSelection(ast.exprMain(path.expression)).?;
                    try tasks.append(arena, .{ .step = .{ .field = selection.field } });
                    try tasks.append(arena, .{ .path = .{ .expression = ast.unaryOperand(path.expression), .receiver = path.receiver, .instance = path.instance } });
                },
                .index => {
                    if (flow.typing.call_index.projectionOf(flow.typing, path.expression)) |found|
                        try tasks.append(arena, .{ .route = .{ .found = found, .instance = path.instance } })
                    else
                        try tasks.append(arena, .{ .step = .element });
                    try tasks.append(arena, .{ .path = .{ .expression = ast.binary(path.expression).lhs, .receiver = path.receiver, .instance = path.instance } });
                },
                .call => {
                    const normal = flow.typing.call_index.callOf(flow.typing, path.expression).?;
                    std.debug.assert(normal.target == .declared and
                        (normal.target.declared == flow.typing.raw_accesses.place or
                            normal.target.declared == flow.typing.raw_accesses.slice_place or
                            normal.target.declared == flow.typing.raw_accesses.view_place));
                    try tasks.append(arena, .{ .step = .element });
                    try tasks.append(arena, .{ .path = .{ .expression = normal.args[0], .receiver = path.receiver, .instance = path.instance } });
                },
                else => @panic("compiler defect: accepted projection has no structural request path"),
            },
        };
        return value;
    }

    fn keptCallbacks(self: *RequestBody, normal: types_mod.NormalizedCall, arguments: []const FactId) !void {
        const flow = self.flow;
        const ast = &flow.program.ast;
        if (normal.target != .declared or !ast.declIsExtern(normal.target.declared)) return;
        const contract = @import("../support/runtime_symbols.zig").signatureOf(ast.tokenText(ast.declName(normal.target.declared))) orelse return;
        if (!contract.starts_task) return;
        for (contract.parameters, 0..) |parameter, ordinal| {
            const callback = parameter.callback orelse continue;
            const inner = callback.address orelse continue;
            const outer = callback.address_argument orelse continue;
            if (ordinal >= arguments.len or outer >= normal.args.len) continue;
            const raw_call = flow.typing.call_index.callOf(flow.typing, ast.withoutGroups(normal.args[outer])) orelse continue;
            if (raw_call.target != .declared or raw_call.target.declared != flow.typing.raw_accesses.address_raw or raw_call.args.len != 1) continue;
            const address = self.expressionFact(raw_call.args[0]) orelse continue;
            try flow.kept_receipts.append(flow.receiptAllocator(), .{ .caller = self.owner, .callback = arguments[ordinal], .address = address, .address_parameter = inner });
        }
    }

    fn retainRangeRequest(self: *RequestBody, source: FactId, range: FactId) !void {
        const flow = self.flow;
        // Borrowing creates a descriptor with its own physical identity.
        flow.views.physicalRecipe(range, .computation);
        try flow.graph().connect(source, range);
        flow.views.rangeRequest(source, range);
    }

    fn call(self: *RequestBody, id: ExprId, result: FactId, array: bool) !void {
        const flow = self.flow;
        const ast = &flow.program.ast;
        const node_call = ast.call(id);
        if (types_mod.variantOrdinalOf(&flow.resolution.variant_ordinals, &flow.typing.variant_uses, ast.withoutGroups(node_call.callee))) |variant| {
            flow.views.product(result);
            flow.views.physicalVariant(result, @enumFromInt(variant));
            const parent = flow.values.by_fact.get(result).?;
            if (flow.out.pool.get(flow.values.typeOf(parent)) != .enum_) {
                for (node_call.args) |argument| _ = try self.expr(argument);
                return;
            }
            for (node_call.args, 0..) |argument, ordinal| {
                const selected: ComponentProjection = .{ .payload = .{ .variant = @enumFromInt(variant), .index = @intCast(ordinal) } };
                const supplied = try self.expr(argument);
                const child = try flow.values.project(flow, parent, selected);
                try flow.views.field(flow.gpa, result, selected, supplied);
                try self.join(supplied, flow.values.rootFact(child));
            }
            return;
        }
        const normal = flow.typing.call_index.callOf(flow.typing, id) orelse {
            for (node_call.args) |argument| _ = try self.expr(argument);
            return;
        };
        flow.views.physicalRecipe(result, .computation);
        if (normal.target.calleeIsValue()) _ = try self.expr(node_call.callee);
        var arguments: std.ArrayList(FactId) = .empty;
        defer arguments.deinit(flow.gpa);
        var writes: std.ArrayList(RequestFlow.Writeback) = .empty;
        defer writes.deinit(flow.gpa);
        var storage_write: ?FactId = null;
        const signature = switch (flow.out.pool.get(try self.through(normal.signature))) {
            .callable => |value| value,
            else => {
                for (normal.args) |argument| _ = try self.expr(argument);
                return;
            },
        };
        const params = try flow.gpa.dupe(types_mod.CallableParam, flow.out.pool.callableParams(signature));
        defer flow.gpa.free(params);
        // This existing certified intrinsic observes/obscures storage without
        // replacing its value. Unknown foreign inout calls still lose unknown
        // request provenance; neither names nor matching signatures confer it.
        const identity_barrier = normal.target == .declared and normal.target.declared == flow.typing.raw_accesses.benchmark_barrier;
        for (normal.args, 0..) |argument, ordinal| {
            const value = try self.expr(argument);
            try arguments.append(flow.gpa, value);
            if (ordinal < params.len and params[ordinal].convention == .inout and !identity_barrier) {
                // A typed fresh cell represents the value after this call.
                // Whole-record and field effects use the same versioned place
                // transport as a direct source assignment, without copying or
                // changing the runtime referent.
                const written = try flow.createValue(params[ordinal].ty, false);
                if (ordinal == 0 and normal.target == .declared and
                    (normal.target.declared == flow.typing.raw_accesses.put or normal.target.declared == flow.typing.raw_accesses.take))
                {
                    flow.views.physicalHeader(written, value);
                    storage_write = written;
                }
                try writes.append(flow.gpa, .{ .parameter = @intCast(ordinal), .destination = written });
                try self.writePlace(argument, written);
            }
        }
        if (storage_write) |written| {
            // The checked storage role owns an out-of-line element summary.
            // Its slots change independently of the preserved physical header
            // and of the nominal type arguments. An offset does not prove that
            // every other live slot was replaced, so this is a weak update.
            const previous = flow.values.by_fact.get(arguments.items[0]).?;
            const replacement = flow.values.by_fact.get(written).?;
            try flow.values.linkBlocked(flow, previous, replacement, true, .element);
            const existing = try self.projectExecutionSource(arguments.items[0], .element);
            const element = if (normal.target.declared == flow.typing.raw_accesses.put) merged: {
                std.debug.assert(arguments.items.len == 3);
                const combined = try flow.createValue(flow.values.typeOf(flow.values.by_fact.get(existing).?), false);
                try self.join(existing, combined);
                try self.join(arguments.items[2], combined);
                break :merged combined;
            } else existing;
            flow.views.product(written);
            try flow.views.field(flow.gpa, written, .element, element);
            const child = try flow.values.project(flow, replacement, .element);
            try self.join(element, flow.values.rootFact(child));
            if (normal.target.declared == flow.typing.raw_accesses.take) {
                std.debug.assert(arguments.items.len == 2);
                flow.views.select(result, arguments.items[0], .element);
                try self.join(existing, result);
            }
        }
        if (normal.target == .array_view or
            (normal.target == .declared and (normal.target.declared == flow.typing.raw_accesses.subspan or
                normal.target.declared == flow.typing.raw_accesses.slice_flatten)))
        {
            // A checked view retains the source storage. Offsets and lengths do
            // not carry element execution intent into the resulting descriptor.
            try flow.graph().connect(arguments.items[0], result);
            return;
        }
        if (normal.target == .declared) {
            const raw = flow.typing.raw_accesses;
            if (raw.columnarVectorSlice(normal.target.declared)) {
                try self.retainRangeRequest(arguments.items[0], result);
                return;
            }
            if (raw.columnarSliceSubspan(normal.target.declared)) {
                const parent = flow.values.by_fact.get(result).?;
                const variant = flow.out.pool.view().successVariantOf(flow.values.typeOf(parent)).?;
                const part: ComponentProjection = .{ .payload = .{ .variant = @enumFromInt(variant), .index = 0 } };
                const payload = try flow.values.project(flow, parent, part);
                const range = try flow.createValue(flow.values.typeOf(payload), false);
                try self.retainRangeRequest(arguments.items[0], range);
                flow.views.product(result);
                try flow.views.field(flow.gpa, result, part, range);
                try self.join(range, flow.values.rootFact(payload));
                return;
            }
        }
        try self.keptCallbacks(normal, arguments.items);
        if (normal.target == .closure_recovery) {
            // Checking already selected this closure's exact capture record.
            // Recovery moves its environment; it neither copies nor erases
            // per-value requests in the corresponding ordinal fields.
            std.debug.assert(arguments.items.len == 1);
            const receiver = arguments.items[0];
            const receiver_value = flow.values.by_fact.get(receiver).?;
            const closure_type = RequestValues.ordinaryType(flow, flow.values.typeOf(receiver_value));
            const closure = flow.out.pool.get(closure_type).closure;
            const destination = flow.values.by_fact.get(result).?;
            std.debug.assert(closure.environment == flow.values.typeOf(destination));
            flow.views.product(result);
            const count = flow.out.pool.view().fieldCount(closure.environment);
            for (0..count) |ordinal| {
                const selected: ComponentProjection = .{ .field = @enumFromInt(ordinal) };
                const captured = try self.projectExecutionSource(receiver, selected);
                const target = try flow.values.project(flow, destination, selected);
                try flow.views.field(flow.gpa, result, selected, captured);
                try self.join(captured, flow.values.rootFact(target));
            }
            return;
        }
        const logical = self.facts.calls.get(id) orelse return;
        if (self.placement != null)
            try self.placed_calls.put(flow.gpa, id, {})
        else
            try self.unplaced_calls.put(flow.gpa, id, {});
        const key = flow.out.builder.instances.items[logical.index()].key;
        const caller = flow.out.builder.instances.items[self.owner.index()].key.body;
        if (key.body == .closure and caller == .declaration and
            flow.typing.raw_accesses.columnarSplitSource(caller.declaration) != null and
            ast.blockOf(self.source.body).tail == id)
        {
            // The canonical split lends both ranges of the incoming owner.
            // Transfer its request to the callback arguments only.
            for (arguments.items[0..2]) |*argument| {
                const ty = flow.values.typeOf(flow.values.by_fact.get(argument.*).?);
                const range = try flow.createValue(ty, false);
                try self.join(argument.*, range);
                try self.retainRangeRequest(self.facts.parameters.items[0], range);
                argument.* = range;
            }
        }
        if (key.body == .erased_entry) {
            const callable = key.body.erased_entry.callable;
            if (flow.out.pool.get(callable) == .closure and flow.out.pool.get(callable).closure.environment == .unit) {
                std.debug.assert(arguments.items.len == 1);
                const shape = flow.values.by_fact.get(arguments.items[0]).?;
                const environment = try flow.values.project(flow, shape, .{ .type_argument = 0 });
                std.debug.assert(flow.values.typeOf(environment) == callable);
                const expected = try flow.values.project(flow, environment, .creator_result);
                const args = try flow.erasedArguments(flow.out.pool.get(callable).closure);
                try flow.noteCall(.{ .caller = self.owner, .site = .{ .address = id }, .placement = self.placement, .logical = logical, .arguments = args, .result = null, .closed_environment = flow.values.rootFact(environment), .creator_result = flow.values.rootFact(expected), .writebacks = &.{} });
                return;
            }
        }
        const source = sourceBody(ast, flow.resolution, flow.typing, key) orelse return;
        if (source.body == .none) {
            if (self.placement) |site| try self.facts.placed_calls.put(flow.gpa, .{ .expression = id, .placement = site }, logical);
            if (array) try flow.seedWritten(result, ast.declReturnRef(source.decl), source.decl, self.owner);
            return;
        }
        const closed_environment: ?FactId = if (key.body == .closure) try self.expr(node_call.callee) else null;
        const creator_result: ?FactId = if (closed_environment) |environment| flow.values.rootFact(try flow.values.project(flow, flow.values.by_fact.get(environment).?, .creator_result)) else null;
        if (source.captures.len != 0) {
            const closure_fact = closed_environment.?;
            const closure_value = flow.values.by_fact.get(closure_fact).?;
            const closure_execution = flow.disposals.value_flow.bodyFor(.{ .closure = flow.typing.closureOf(key.body.closure).expr }).?;
            var writable: std.AutoHashMapUnmanaged(BindingId, void) = .empty;
            defer writable.deinit(flow.gpa);
            for (flow.disposals.value_flow.writebacksOf(closure_execution)) |binding| try writable.put(flow.gpa, binding, {});
            const destinations = try flow.gpa.alloc(?FactId, source.captures.len);
            defer flow.gpa.free(destinations);
            @memset(destinations, null);
            for (source.captures, 0..) |captured_input, ordinal| {
                const captured = try flow.values.project(flow, closure_value, .{ .field = @enumFromInt(ordinal) });
                try arguments.append(flow.gpa, flow.values.rootFact(captured));
                if (writable.contains(captured_input.binding)) {
                    const written = try flow.createValue(RequestValues.ordinaryType(flow, flow.values.typeOf(captured)), false);
                    destinations[ordinal] = written;
                    try writes.append(flow.gpa, .{ .parameter = @intCast(source.params.len + ordinal), .destination = written });
                }
            }
            try self.captureWritebacks(source, destinations);
        }
        const owned: RequestFlow.Call = take: {
            const args = try arguments.toOwnedSlice(flow.gpa);
            errdefer flow.gpa.free(args);
            const writebacks = try writes.toOwnedSlice(flow.gpa);
            break :take .{ .caller = self.owner, .site = .{ .source = id }, .placement = self.placement, .logical = logical, .arguments = args, .result = result, .writebacks = writebacks, .closed_environment = closed_environment, .creator_result = creator_result };
        };
        try flow.noteCall(owned);
    }
};

/// Consumes the ownership pass's execution order and control edges. The only
/// new topology is sparse reaching-definition inputs at demanded CFG joins.
/// Single-predecessor regions share persistent definition roots, so a long
/// chain never copies or searches all live bindings at each block.
const RequestExecution = struct {
    const Cfg = @import("../ownership/cfg.zig");
    const BlockId = Cfg.BlockId;
    const Range = struct { start: usize, end: usize };
    const Input = struct { block: BlockId, binding: BindingId };
    const Work = struct { block: BlockId, region: BlockId, definitions: RepresentationFacts.Definitions.Root };
    body: *RequestBody,
    source: Cfg.ValueFlow.Body,
    definitions: RepresentationFacts.Definitions,
    predecessors: []Range = &.{},
    incoming: []BlockId = &.{},
    children: []Range = &.{},
    descendants: []BlockId = &.{},
    regions: []BlockId = &.{},
    exits: []RepresentationFacts.Definitions.Root = &.{},
    inputs: std.AutoHashMapUnmanaged(Input, RepresentationFacts.FactId) = .empty,
    pending: std.ArrayList(Input) = .empty,
    initial: RepresentationFacts.Definitions.Root = .empty,
    current: RepresentationFacts.Definitions.Root = .empty,
    region: BlockId = .none,
    guard: BlockId = .none,
    guards: std.AutoHashMapUnmanaged(BlockId, RepresentationFacts.FactId) = .empty,
    pending_guards: std.ArrayList(BlockId) = .empty,
    block_visits: usize = 0,
    input_edges: usize = 0,

    fn init(body: *RequestBody, source: Cfg.ValueFlow.Body) !RequestExecution {
        var self: RequestExecution = .{ .body = body, .source = source, .definitions = .init(body.flow.gpa) };
        errdefer self.deinit();
        const gpa = body.flow.gpa;
        const count = source.blocks.end - source.blocks.start;
        self.predecessors = try gpa.alloc(Range, count);
        @memset(self.predecessors, .{ .start = 0, .end = 0 });
        self.children = try gpa.alloc(Range, count);
        @memset(self.children, .{ .start = 0, .end = 0 });
        self.regions = try gpa.alloc(BlockId, count);
        @memset(self.regions, .none);
        self.exits = try gpa.alloc(RepresentationFacts.Definitions.Root, count);
        @memset(self.exits, .empty);
        const flow = &body.flow.disposals.value_flow;
        var total: usize = 0;
        for (source.blocks.start..source.blocks.end) |ordinal| {
            if (!self.reached(.at(ordinal))) continue;
            const block = flow.blocks[ordinal];
            for (flow.edges[block.edges.start..block.edges.end]) |target| {
                if (!self.reached(target)) continue;
                self.predecessors[self.local(target)].end += 1;
                total += 1;
            }
        }
        self.incoming = try gpa.alloc(BlockId, total);
        var offset: usize = 0;
        for (self.predecessors) |*range| {
            const length = range.end;
            range.* = .{ .start = offset, .end = offset };
            offset += length;
        }
        for (source.blocks.start..source.blocks.end) |ordinal| {
            if (!self.reached(.at(ordinal))) continue;
            const block = flow.blocks[ordinal];
            for (flow.edges[block.edges.start..block.edges.end]) |target| {
                if (!self.reached(target)) continue;
                const range = &self.predecessors[self.local(target)];
                self.incoming[range.end] = .at(ordinal);
                range.end += 1;
            }
        }
        total = 0;
        for (source.blocks.start..source.blocks.end) |ordinal| {
            const id: BlockId = .at(ordinal);
            if (!self.reached(id) or id == source.entry) continue;
            const range = self.predecessors[self.local(id)];
            if (range.end - range.start != 1) continue;
            self.children[self.local(self.incoming[range.start])].end += 1;
            total += 1;
        }
        self.descendants = try gpa.alloc(BlockId, total);
        offset = 0;
        for (self.children) |*range| {
            const length = range.end;
            range.* = .{ .start = offset, .end = offset };
            offset += length;
        }
        for (source.blocks.start..source.blocks.end) |ordinal| {
            const id: BlockId = .at(ordinal);
            if (!self.reached(id) or id == source.entry) continue;
            const predecessors = self.predecessors[self.local(id)];
            if (predecessors.end - predecessors.start != 1) continue;
            const range = &self.children[self.local(self.incoming[predecessors.start])];
            self.descendants[range.end] = id;
            range.end += 1;
        }
        const operations = flow.operations.slice();
        for (source.blocks.start..source.blocks.end) |ordinal| {
            const range = flow.blocks[ordinal].operations;
            for (range.start..range.end) |operation| {
                if (operations.items(.tag)[operation] != .init) continue;
                const binding = operations.items(.place)[operation].root;
                if (binding == .none or body.binding_patterns.contains(binding)) continue;
                const pattern = try body.flow.type_uses.bindingPattern(body.flow, binding, body.source.decl, body.owner);
                try body.binding_patterns.put(gpa, binding, pattern);
            }
        }
        var bindings = body.bindings.iterator();
        while (bindings.next()) |entry|
            self.initial = try self.definitions.put(self.initial, entry.key_ptr.*, entry.value_ptr.fact);
        return self;
    }

    fn deinit(self: *RequestExecution) void {
        const gpa = self.body.flow.gpa;
        self.definitions.deinit();
        gpa.free(self.predecessors);
        gpa.free(self.incoming);
        gpa.free(self.children);
        gpa.free(self.descendants);
        gpa.free(self.regions);
        gpa.free(self.exits);
        self.inputs.deinit(gpa);
        self.pending.deinit(gpa);
        self.guards.deinit(gpa);
        self.pending_guards.deinit(gpa);
    }

    fn local(self: *const RequestExecution, block: BlockId) usize {
        std.debug.assert(block.index() >= self.source.blocks.start and block.index() < self.source.blocks.end);
        return block.index() - self.source.blocks.start;
    }

    fn reached(self: *const RequestExecution, block: BlockId) bool {
        return block != .none and self.body.flow.disposals.value_flow.dominators[block.index()] != .none;
    }

    fn input(self: *RequestExecution, region: BlockId, binding: BindingId) !RepresentationFacts.FactId {
        if (region == self.source.entry) {
            if (self.definitions.get(self.initial, binding)) |known| return known;
        }
        const key: Input = .{ .block = region, .binding = binding };
        if (self.inputs.get(key)) |known| return known;
        const fact = try self.body.flow.createValue(try self.body.through(self.body.flow.typing.bindingType(binding)), false);
        try self.body.seedBinding(binding, fact);
        try self.inputs.put(self.body.flow.gpa, key, fact);
        try self.pending.append(self.body.flow.gpa, key);
        return fact;
    }

    fn read(self: *RequestExecution, binding: BindingId) !RepresentationFacts.FactId {
        return self.definitions.get(self.current, binding) orelse try self.input(self.region, binding);
    }

    fn define(self: *RequestExecution, binding: BindingId, fact: RepresentationFacts.FactId) !void {
        self.current = try self.definitions.put(self.current, binding, fact);
    }

    fn connectGuard(self: *RequestExecution, destination: RepresentationFacts.FactId) !void {
        if (self.guard == .none) return;
        const flow = self.body.flow;
        const entry = try self.guards.getOrPut(flow.gpa, self.guard);
        if (!entry.found_existing) {
            entry.value_ptr.* = try flow.graph().add(false);
            try self.pending_guards.append(flow.gpa, self.guard);
        }
        try flow.graph().connect(entry.value_ptr.*, destination);
    }

    fn run(self: *RequestExecution) !void {
        const gpa = self.body.flow.gpa;
        var work: std.ArrayList(Work) = .empty;
        defer work.deinit(gpa);
        for (self.source.blocks.start..self.source.blocks.end) |ordinal| {
            const id: BlockId = .at(ordinal);
            if (!self.reached(id)) continue;
            const predecessors = self.predecessors[self.local(id)];
            if (id != self.source.entry and predecessors.end - predecessors.start == 1) continue;
            try work.append(gpa, .{ .block = id, .region = id, .definitions = .empty });
        }
        while (work.pop()) |item| {
            self.block_visits += 1;
            const at = self.local(item.block);
            std.debug.assert(self.regions[at] == .none);
            self.regions[at] = item.region;
            self.region = item.region;
            self.current = item.definitions;
            self.guard = self.body.flow.disposals.value_flow.blocks[item.block.index()].guard;
            try self.body.executeBlock(item.block);
            self.exits[at] = self.current;
            const children = self.children[at];
            for (self.descendants[children.start..children.end]) |child|
                try work.append(gpa, .{ .block = child, .region = item.region, .definitions = self.current });
        }
        // Each region's input is minted before its incoming dependencies are
        // followed. Backedges therefore close finite equations without source
        // reexecution, native recursion, or an arbitrary traversal-depth cap.
        var cursor: usize = 0;
        while (cursor < self.pending.items.len) : (cursor += 1) {
            const key = self.pending.items[cursor];
            const destination = self.inputs.get(key).?;
            const predecessors = self.predecessors[self.local(key.block)];
            for (self.incoming[predecessors.start..predecessors.end]) |predecessor| {
                self.input_edges += 1;
                const at = self.local(predecessor);
                const source = self.definitions.get(self.exits[at], key.binding) orelse try self.input(self.regions[at], key.binding);
                try self.body.join(source, destination);
            }
        }
        // Resolve after all execution events so joins are free to run before
        // their predecessor. Each needed predicate and its outer guard are
        // connected once, even when many writes share the same condition.
        cursor = 0;
        const previous_placement = self.body.placement;
        defer self.body.placement = previous_placement;
        while (cursor < self.pending_guards.items.len) : (cursor += 1) {
            const block = self.pending_guards.items[cursor];
            const destination = self.guards.get(block).?;
            const row = self.body.flow.disposals.value_flow.blocks[block.index()];
            const predicate = row.predicate.?;
            self.body.placement = predicate.placement;
            if (self.body.expressionFact(predicate.expression)) |condition|
                try self.body.flow.graph().connect(condition, destination);
            self.guard = row.guard;
            try self.connectGuard(destination);
        }
    }
};

/// Request patterns describe source TypeUses, never logical types or runtime
/// storage. Nominal children are projected lazily, so a recursive borrowed
/// field does not eagerly expand an unbounded family of argument patterns.
const TypeOriginProjection = union(enum) { project: ComponentProjection, transparent, unsupported };

fn typeOriginProjection(step: types_mod.ImplementationParameters.Step) TypeOriginProjection {
    return switch (step) {
        .argument => |argument| .{ .project = .{ .type_argument = argument.index } },
        .array => .{ .project = .element },
        .borrow_ => .transparent,
        .array_length, .callable_parameter, .callable_result => .unsupported,
    };
}

/// Flat, canonical lexical substitutions. No parent-environment links are
/// stored: arguments are resolved in the outer scope before a scope is interned.
const RequestLogicalScopes = struct {
    const Id = enum(u32) { none = 0, _ };
    const Context = struct {
        pub fn hash(_: @This(), key: types_mod.Instantiation) u64 {
            var h: std.hash.Wyhash = .init(0);
            std.hash.autoHash(&h, key.decl);
            std.hash.autoHash(&h, key.impl);
            std.hash.autoHash(&h, key.self_ty);
            std.hash.autoHash(&h, key.args.len);
            h.update(std.mem.sliceAsBytes(key.args));
            std.hash.autoHash(&h, key.impl_args.len);
            h.update(std.mem.sliceAsBytes(key.impl_args));
            return h.final();
        }
        pub fn eql(_: @This(), a: types_mod.Instantiation, b: types_mod.Instantiation) bool {
            return a.decl == b.decl and a.impl == b.impl and a.self_ty == b.self_ty and
                std.mem.eql(TypeId, a.args, b.args) and std.mem.eql(TypeId, a.impl_args, b.impl_args);
        }
    };
    entries: std.ArrayList(types_mod.Instantiation) = .empty,
    index: std.HashMapUnmanaged(types_mod.Instantiation, Id, Context, std.hash_map.default_max_load_percentage) = .empty,

    fn deinit(self: *RequestLogicalScopes, gpa: std.mem.Allocator) void {
        for (self.entries.items) |entry| {
            gpa.free(entry.args);
            gpa.free(entry.impl_args);
        }
        self.entries.deinit(gpa);
        self.index.deinit(gpa);
    }
    fn intern(self: *RequestLogicalScopes, gpa: std.mem.Allocator, key: types_mod.Instantiation) !Id {
        if (self.index.get(key)) |known| return known;
        const args = try gpa.dupe(TypeId, key.args);
        errdefer gpa.free(args);
        const impl_args = try gpa.dupe(TypeId, key.impl_args);
        errdefer gpa.free(impl_args);
        var owned = key;
        owned.args = args;
        owned.impl_args = impl_args;
        const id: Id = @enumFromInt(std.math.cast(u32, self.entries.items.len + 1) orelse return error.OutOfMemory);
        try self.entries.ensureUnusedCapacity(gpa, 1);
        try self.index.put(gpa, owned, id);
        self.entries.appendAssumeCapacity(owned);
        return id;
    }
    fn get(self: *const RequestLogicalScopes, id: Id) types_mod.Instantiation {
        std.debug.assert(id != .none);
        return self.entries.items[@intFromEnum(id) - 1];
    }
};

const RequestPatterns = struct {
    const Id = enum(u32) { ordinary = 0, _ };
    const Array = struct { requested: bool, element: Id };
    const Projection = struct { base: Id, ty: TypeId, step: ComponentProjection };
    const Admission = struct {
        context: InstanceId,
        environment: Id,
        secondary: Id = .ordinary,
        logical: RequestLogicalScopes.Id = .none,
        receiver: Id,
        receiver_type: TypeId = .poison,
        state: types_mod.BoundAdmissionId,
        ordinal: u32,
    };
    const Nominal = struct { declaration: DeclId, arguments: []const Id, requested: bool = false };
    const Node = struct {
        kind: enum { array, nominal, callable, parameter, call_input, creator_result, projection, admission, joined },
        requested: bool = false,
        creator_owner: InstanceId = .none,
        element: Id = .ordinary,
        declaration: DeclId = .none,
        arguments: []const Id = &.{},
        parameter_key: RepresentationFacts.TypeParameterKey = .{ .owner = .none, .ordinal = 0 },
        call_input: RequestFlow.CallTypeInputKey = .{ .caller = .none, .logical = .none, .expression = .none, .placement = null, .parameter = .{ .owner = .none, .ordinal = 0 } },
        projection: Projection = .{ .base = .ordinary, .ty = .poison, .step = .element },
        admission: Admission = .{ .context = @enumFromInt(0), .environment = .ordinary, .receiver = .ordinary, .state = @enumFromInt(0), .ordinal = 0 },
    };
    const NominalContext = struct {
        pub fn hash(_: @This(), key: Nominal) u64 {
            var h = std.hash.Wyhash.init(0);
            std.hash.autoHash(&h, key.declaration);
            std.hash.autoHash(&h, key.requested);
            h.update(std.mem.sliceAsBytes(key.arguments));
            return h.final();
        }
        pub fn eql(_: @This(), a: Nominal, b: Nominal) bool {
            return a.declaration == b.declaration and a.requested == b.requested and std.mem.eql(Id, a.arguments, b.arguments);
        }
    };
    const CallableContext = struct {
        pub fn hash(_: @This(), parts: []const Id) u64 {
            return std.hash.Wyhash.hash(0, std.mem.sliceAsBytes(parts));
        }
        pub fn eql(_: @This(), a: []const Id, b: []const Id) bool {
            return std.mem.eql(Id, a, b);
        }
    };
    // Ordered parameter patterns followed by the result pattern. These are
    // source schemas, never runtime fields of a callable value.
    callables: std.HashMapUnmanaged([]const Id, Id, CallableContext, std.hash_map.default_max_load_percentage) = .empty,
    nodes: std.MultiArrayList(Node) = .empty,
    arrays: std.AutoHashMapUnmanaged(Array, Id) = .empty,
    projections: std.AutoHashMapUnmanaged(Projection, Id) = .empty,
    admissions: std.AutoHashMapUnmanaged(Admission, Id) = .empty,
    joins: std.HashMapUnmanaged(Nominal, Id, NominalContext, std.hash_map.default_max_load_percentage) = .empty,
    parameters: std.AutoHashMapUnmanaged(RepresentationFacts.TypeParameterKey, Id) = .empty,
    call_inputs: std.AutoHashMapUnmanaged(RequestFlow.CallTypeInputKey, Id) = .empty,
    creator_results: std.AutoHashMapUnmanaged(InstanceId, Id) = .empty,
    nominals: std.HashMapUnmanaged(Nominal, Id, NominalContext, std.hash_map.default_max_load_percentage) = .empty,

    fn deinit(self: *RequestPatterns, gpa: std.mem.Allocator) void {
        for (self.nodes.items(.arguments)) |arguments| if (arguments.len != 0) gpa.free(arguments);
        self.nodes.deinit(gpa);
        self.arrays.deinit(gpa);
        self.projections.deinit(gpa);
        self.admissions.deinit(gpa);
        self.joins.deinit(gpa);
        self.parameters.deinit(gpa);
        self.call_inputs.deinit(gpa);
        self.creator_results.deinit(gpa);
        self.nominals.deinit(gpa);
        self.callables.deinit(gpa);
    }

    fn creatorResult(self: *RequestPatterns, gpa: std.mem.Allocator, owner: InstanceId) !Id {
        const row = try self.creator_results.getOrPut(gpa, owner);
        if (row.found_existing) return row.value_ptr.*;
        errdefer _ = self.creator_results.remove(owner);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .creator_result, .creator_owner = owner });
        row.value_ptr.* = id;
        return id;
    }

    fn callInput(self: *RequestPatterns, gpa: std.mem.Allocator, key: RequestFlow.CallTypeInputKey) !Id {
        const row = try self.call_inputs.getOrPut(gpa, key);
        if (row.found_existing) return row.value_ptr.*;
        errdefer _ = self.call_inputs.remove(key);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .call_input, .call_input = key });
        row.value_ptr.* = id;
        return id;
    }

    fn callable(self: *RequestPatterns, gpa: std.mem.Allocator, parts: []const Id) !Id {
        std.debug.assert(parts.len != 0);
        var ordinary = true;
        for (parts) |part| ordinary = ordinary and part == .ordinary;
        if (ordinary) return .ordinary;
        const entry = try self.callables.getOrPut(gpa, parts);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.callables.remove(parts);
        const owned = try gpa.dupe(Id, parts);
        errdefer gpa.free(owned);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .callable, .arguments = owned });
        entry.key_ptr.* = owned;
        entry.value_ptr.* = id;
        return id;
    }

    fn callableResult(self: *const RequestPatterns, pattern: Id) ?Id {
        if (pattern == .ordinary) return .ordinary;
        const index = @intFromEnum(pattern) - 1;
        if (self.nodes.items(.kind)[index] != .callable) return null;
        const parts = self.nodes.items(.arguments)[index];
        std.debug.assert(parts.len != 0);
        return parts[parts.len - 1];
    }

    fn admitted(self: *RequestPatterns, gpa: std.mem.Allocator, key: Admission) !Id {
        const entry = try self.admissions.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.admissions.remove(key);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .admission, .admission = key });
        entry.value_ptr.* = id;
        return id;
    }

    fn joined(self: *RequestPatterns, gpa: std.mem.Allocator, inputs: []const Id) !Id {
        if (inputs.len == 0) return .ordinary;
        if (inputs.len == 1) return inputs[0];
        const key: Nominal = .{ .declaration = .none, .arguments = inputs };
        const entry = try self.joins.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.joins.remove(key);
        const owned = try gpa.dupe(Id, inputs);
        errdefer gpa.free(owned);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .joined, .arguments = owned });
        entry.key_ptr.arguments = owned;
        entry.value_ptr.* = id;
        return id;
    }

    fn parameter(self: *RequestPatterns, gpa: std.mem.Allocator, key: RepresentationFacts.TypeParameterKey) !Id {
        const entry = try self.parameters.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.parameters.remove(key);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .parameter, .parameter_key = key });
        entry.value_ptr.* = id;
        return id;
    }

    fn projected(self: *RequestPatterns, gpa: std.mem.Allocator, base: Id, ty: TypeId, step: ComponentProjection) !Id {
        if (base == .ordinary) return .ordinary;
        const key: Projection = .{ .base = base, .ty = ty, .step = step };
        const entry = try self.projections.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.projections.remove(key);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .projection, .projection = key });
        entry.value_ptr.* = id;
        return id;
    }

    fn array(self: *RequestPatterns, gpa: std.mem.Allocator, requested: bool, element: Id) !Id {
        if (!requested and element == .ordinary) return .ordinary;
        const entry = try self.arrays.getOrPut(gpa, .{ .requested = requested, .element = element });
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.arrays.remove(.{ .requested = requested, .element = element });
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .array, .requested = requested, .element = element });
        entry.value_ptr.* = id;
        return id;
    }

    fn nominal(self: *RequestPatterns, gpa: std.mem.Allocator, declaration: DeclId, arguments: []const Id) !Id {
        return self.nominalRequest(gpa, declaration, arguments, false);
    }

    fn nominalRequest(self: *RequestPatterns, gpa: std.mem.Allocator, declaration: DeclId, arguments: []const Id, requested: bool) !Id {
        const key: Nominal = .{ .declaration = declaration, .arguments = arguments, .requested = requested };
        const entry = try self.nominals.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.nominals.remove(key);
        const owned = try gpa.dupe(Id, arguments);
        errdefer gpa.free(owned);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .nominal, .declaration = declaration, .arguments = owned, .requested = requested });
        entry.key_ptr.arguments = owned;
        entry.value_ptr.* = id;
        return id;
    }
};

const ImplementationOriginCache = types_mod.ImplementationOriginCache;

/// Normalizes accepted syntax recipes, not types. An environment is an
/// interned ordered argument pattern for one lexical parameter owner. Child
/// evaluations use an explicit stack; alias depth never consumes native stack.
const RequestTypeUses = struct {
    const Id = RequestPatterns.Id;
    const Query = struct { at: TokenId, within: DeclId, environment: Id, secondary: Id, logical: RequestLogicalScopes.Id, context: InstanceId };
    const AdmissionEnvironment = struct { context: InstanceId, environment: Id, secondary: Id, logical: RequestLogicalScopes.Id, receiver: Id, receiver_type: TypeId, state: types_mod.BoundAdmissionId };
    const Scope = struct { environment: Id, secondary: Id = .ordinary, logical: RequestLogicalScopes.Id };
    const ImplementingTraitEnvironment = struct { context: InstanceId, scope: Scope, trait: DeclId, receiver: Id, receiver_type: TypeId };
    const ImplementingTraitBinding = struct { key: ImplementingTraitEnvironment, implementation: types_mod.ImplementationId };
    const TraitScope = struct { trait: DeclId, scope: Scope };
    const CallTraitArgument = struct { caller: InstanceId, expression: ExprId, placement: ?@import("../ownership/cfg.zig").Placement, ordinal: u32, scope: Scope, receiver: Id, receiver_type: TypeId };
    const ContextualCallableKey = struct { owner: DeclId, subject: TypeId };
    const ContextualCallableSources = struct {
        signature: ?TypeId = null,
        owners: []const types_mod.BoundAdmissionOwner = &.{},
        complete: bool = true,
    };
    const Frame = struct {
        written: node.TypeRef,
        within: DeclId,
        environment: Id,
        secondary: Id = .ordinary,
        logical: RequestLogicalScopes.Id = .none,
        action: enum { enter, array, product, callable, application, associated, implementing_scope, alias } = .enter,
        start: usize = 0,
        declaration: DeclId = .none,
        alias: bool = false,
        auxiliary_start: usize = 0,
        implementing_binding: ?ImplementingTraitBinding = null,
        implementing_scope: ?TraitScope = null,

        fn query(self: Frame, context: InstanceId) Query {
            return .{
                .at = self.written.at,
                .within = self.within,
                .environment = self.environment,
                .secondary = self.secondary,
                .logical = self.logical,
                .context = context,
            };
        }
    };
    patterns: RequestPatterns = .{},
    logical_scopes: RequestLogicalScopes = .{},
    body_scopes: std.AutoHashMapUnmanaged(InstanceId, RequestLogicalScopes.Id) = .empty,
    implementation_origins: ImplementationOriginCache = .{},
    normalized: std.AutoHashMapUnmanaged(Query, Id) = .empty,
    read_frames: std.ArrayList(Frame) = .empty,
    read_results: std.ArrayList(Id) = .empty,
    admission_values: std.AutoHashMapUnmanaged(RequestPatterns.Admission, RequestValueId) = .empty,
    pending_admissions: std.ArrayList(RequestPatterns.Admission) = .empty,
    admission_cursor: usize = 0,
    admission_environments: std.AutoHashMapUnmanaged(AdmissionEnvironment, Scope) = .empty,
    implementing_traits: std.AutoHashMapUnmanaged(ImplementingTraitEnvironment, Scope) = .empty,
    call_trait_arguments: std.AutoHashMapUnmanaged(CallTraitArgument, Id) = .empty,
    contextual_callable_sources: std.AutoHashMapUnmanaged(ContextualCallableKey, ContextualCallableSources) = .empty,

    fn deinit(self: *RequestTypeUses, gpa: std.mem.Allocator) void {
        self.patterns.deinit(gpa);
        self.logical_scopes.deinit(gpa);
        self.body_scopes.deinit(gpa);
        self.implementation_origins.deinit(gpa);
        self.normalized.deinit(gpa);
        self.read_frames.deinit(gpa);
        self.read_results.deinit(gpa);
        self.admission_values.deinit(gpa);
        self.pending_admissions.deinit(gpa);
        self.admission_environments.deinit(gpa);
        self.implementing_traits.deinit(gpa);
        self.call_trait_arguments.deinit(gpa);
        var contextual = self.contextual_callable_sources.valueIterator();
        while (contextual.next()) |value| gpa.free(value.owners);
        self.contextual_callable_sources.deinit(gpa);
    }

    const AssociatedBody = struct { declaration: DeclId, environment: Id, secondary: Id = .ordinary, logical: RequestLogicalScopes.Id };

    fn associated(self: *RequestTypeUses, flow: *RequestFlow, context: InstanceId, selection: types_mod.AssociatedSelection, patterns: []const Id, root_scope: Scope, trait_scope: ?TraitScope) !?AssociatedBody {
        const ast = &flow.program.ast;
        const receiver = try self.resolveType(flow, root_scope.logical, selection.receiver);
        const arguments = try flow.gpa.alloc(TypeId, selection.args.len);
        defer flow.gpa.free(arguments);
        for (selection.args, arguments) |argument, *actual| actual.* = try self.resolveType(flow, root_scope.logical, argument);
        const choice = try flow.out.pool.implementationChoice(selection.trait, arguments, receiver) orelse return null;
        const view = flow.out.pool.view();
        const selected = selectedMember(ast, &view, choice, selection.member) orelse return null;
        if (selected.body != .declaration) return null;
        const receiver_pattern = patterns[0];
        if (choice.supplier != .declared) return null;
        var admitted_patterns: std.ArrayList(Id) = .empty;
        defer admitted_patterns.deinit(flow.gpa);
        if (selection.admissions.len != 0) {
            const lanes = try flow.gpa.alloc(Id, selection.admissions.len);
            defer flow.gpa.free(lanes);
            for (selection.args, 0..) |_, ordinal| {
                for (selection.admissions, lanes) |state, *pattern| {
                    const admission = flow.typing.admission(state);
                    std.debug.assert(admission.trait == selection.trait and admission.args.len == selection.args.len);
                    const scope = if (trait_scope != null and admission.owner == .declaration and admission.owner.declaration == trait_scope.?.trait) trait_scope.?.scope else root_scope;
                    pattern.* = try self.patterns.admitted(flow.gpa, .{ .context = context, .environment = scope.environment, .secondary = scope.secondary, .logical = scope.logical, .receiver = receiver_pattern, .receiver_type = receiver, .state = state, .ordinal = @intCast(ordinal) });
                }
                try admitted_patterns.append(flow.gpa, try self.patterns.joined(flow.gpa, lanes));
            }
        }
        const bound_patterns = if (selection.admissions.len != 0) admitted_patterns.items else patterns[1..];
        const parameters = typecheck.bodyParametersOf(ast, flow.resolution, flow.typing, selected.body.declaration);
        const instance = try parameters.instantiation(flow.gpa, selected.body, selected.body.declaration, &.{}, selected.self_ty, selected.impl_args);
        defer flow.gpa.free(instance.args);
        const logical = try self.logical_scopes.intern(flow.gpa, instance);
        if (parameters.provided) {
            const environment = try self.patterns.nominal(flow.gpa, parameters.owner, bound_patterns);
            const secondary = try self.patterns.nominal(flow.gpa, selected.body.declaration, &.{receiver_pattern});
            return .{ .declaration = selected.body.declaration, .environment = environment, .secondary = secondary, .logical = logical };
        }
        const environment = try self.implementationEnvironment(flow, choice.supplier.declared, receiver, arguments, receiver_pattern, bound_patterns);
        return .{ .declaration = selected.body.declaration, .environment = environment, .logical = logical };
    }

    /// Bind only the current implementation's original trait declaration;
    /// this is an identity lookup in the accepted row, never another matcher.
    fn implementingTraitBinding(self: *RequestTypeUses, flow: *RequestFlow, context: InstanceId, owner: types_mod.BoundAdmissionOwner, outer: Scope, receiver: Id, receiver_type: TypeId) ?ImplementingTraitBinding {
        if (owner != .declaration) return null;
        const trait = owner.declaration;
        const logical = self.logical_scopes.get(outer.logical);
        const id = flow.typing.implementationIdOf(logical.decl) orelse return null;
        const implementation = flow.typing.implementations[id.index()];
        if (implementation.trait != trait.index() or implementation.decl != logical.impl) return null;
        return .{ .key = .{ .context = context, .scope = outer, .trait = trait, .receiver = receiver, .receiver_type = receiver_type }, .implementation = id };
    }

    /// Both the normalizer's explicit stack and the outside call-port queue
    /// finish the same flat logical/request binding through this routine.
    fn finishImplementingTraitScope(self: *RequestTypeUses, flow: *RequestFlow, binding: ImplementingTraitBinding, arguments: []const Id) !Scope {
        if (self.implementing_traits.get(binding.key)) |known| return known;
        const implementation = flow.typing.implementations[binding.implementation.index()];
        std.debug.assert(arguments.len == implementation.args.len);
        const requests = try flow.gpa.alloc(Id, arguments.len + 1);
        defer flow.gpa.free(requests);
        @memcpy(requests[0..arguments.len], arguments);
        requests[arguments.len] = binding.key.receiver;
        const semantic = try flow.gpa.alloc(TypeId, arguments.len + 1);
        defer flow.gpa.free(semantic);
        for (implementation.args, 0..) |ty, ordinal| semantic[ordinal] = try self.resolveType(flow, binding.key.scope.logical, ty);
        semantic[arguments.len] = binding.key.receiver_type;
        const scope: Scope = .{
            .environment = try self.patterns.nominal(flow.gpa, binding.key.trait, requests),
            .logical = try self.logical_scopes.intern(flow.gpa, .{ .decl = binding.key.trait, .args = semantic, .self_ty = binding.key.receiver_type }),
        };
        try self.implementing_traits.put(flow.gpa, binding.key, scope);
        return scope;
    }

    /// Called only by the outside type-input work queue. Nested source reads
    /// inside readWithin use its pending frames instead of entering it again.
    fn implementingTraitScope(self: *RequestTypeUses, flow: *RequestFlow, context: InstanceId, owner: types_mod.BoundAdmissionOwner, outer: Scope, receiver: Id, receiver_type: TypeId) !Scope {
        const binding = self.implementingTraitBinding(flow, context, owner, outer, receiver, receiver_type) orelse return outer;
        if (self.implementing_traits.get(binding.key)) |known| return known;
        const implementation = flow.typing.implementations[binding.implementation.index()];
        const written = flow.program.ast.typeArgs(flow.program.ast.declTraitArgs(implementation.decl));
        std.debug.assert(written.len == implementation.args.len);
        const requests = try flow.gpa.alloc(Id, written.len);
        defer flow.gpa.free(requests);
        for (written, requests) |argument, *request| request.* = try self.readWithin(flow, argument, implementation.decl, outer, context);
        return self.finishImplementingTraitScope(flow, binding, requests);
    }

    fn implementationEnvironment(self: *RequestTypeUses, flow: *RequestFlow, id: types_mod.ImplementationId, receiver: TypeId, arguments: []const TypeId, receiver_pattern: Id, bound_patterns: []const Id) !Id {
        const view = flow.out.pool.view();
        const implementation = view.implementations[id.index()];
        const origins = try self.implementation_origins.get(flow.gpa, &view, view.implementations, id);
        const arguments_patterns = try flow.gpa.alloc(Id, origins.origins.len + 1);
        defer flow.gpa.free(arguments_patterns);
        for (origins.origins, 0..) |maybe_origin, ordinal| {
            arguments_patterns[ordinal] = .ordinary;
            const origin = maybe_origin orelse continue;
            const pattern: Id = switch (origin.root) {
                .receiver => receiver_pattern,
                .argument => |index| if (index < bound_patterns.len) bound_patterns[index] else .ordinary,
            };
            const ty: TypeId = switch (origin.root) {
                .receiver => receiver,
                .argument => |index| arguments[index],
            };
            arguments_patterns[ordinal] = try self.projectImplementationPattern(flow, ty, pattern, origins.path(origin));
        }
        arguments_patterns[origins.origins.len] = receiver_pattern;
        const environment = try self.patterns.nominal(flow.gpa, implementation.decl, arguments_patterns);
        return environment;
    }

    /// Read the resolver's source receiver identity, never its erased TypeId.
    /// Type arguments written in an alias remain compile-time ports even when
    /// the receiver has no stored fields or no runtime receiver parameter.
    fn staticReceiverPattern(self: *RequestTypeUses, flow: *RequestFlow, call: RequestFlow.Call) !Id {
        const ast = &flow.program.ast;
        const source_expression = if (flow.typing.call_index.functionValueOf(flow.typing, call.sourceExpression().?) != null) call.sourceExpression().? else ast.call(call.sourceExpression().?).callee;
        const callee = typecheck.postfixSelection(ast, source_expression);
        if (ast.exprTag(callee) != .field or typecheck.isPostfixCallee(ast, flow.resolution, callee)) return .ordinary;
        const receiver = typecheck.fieldBase(ast, callee);
        const binding = flow.resolution.targetOf(receiver);
        if (binding == .none) return .ordinary;
        return switch (flow.resolution.kindOf(binding)) {
            .type_alias => alias: {
                const declaration = flow.resolution.declaredBy(binding);
                break :alias self.read(flow, ast.declReturnRef(declaration), declaration, .ordinary, call.caller);
            },
            .type_parameter => self.patterns.parameter(flow.gpa, .{ .owner = flow.resolution.typeParameterOwner(binding), .ordinal = flow.resolution.paramIndexOf(binding) }),
            .declared_type => self.patterns.nominal(flow.gpa, flow.resolution.declaredBy(binding), &.{}),
            else => .ordinary,
        };
    }

    /// Read only the selected trait-argument ordinal. Its original admitted
    /// sources were retained by checking; no bound or head is matched here.
    fn callTraitArgument(self: *RequestTypeUses, flow: *RequestFlow, call: RequestFlow.Call, record: types_mod.CallImpl, ordinal: u32, receiver: Id, receiver_type: TypeId) !Id {
        const normal = flow.typing.call_index.callOf(flow.typing, call.sourceExpression().?) orelse return .ordinary;
        if (normal.trait_bound_admissions.len == 0) return .ordinary;
        std.debug.assert(ordinal < record.args.len);
        const outer: Scope = .{ .environment = .ordinary, .logical = try self.bodyScope(flow, call.caller) };
        const key: CallTraitArgument = .{ .caller = call.caller, .expression = call.sourceExpression().?, .placement = call.placement, .ordinal = ordinal, .scope = outer, .receiver = receiver, .receiver_type = receiver_type };
        if (self.call_trait_arguments.get(key)) |known| return known;
        const lanes = try flow.gpa.alloc(Id, normal.trait_bound_admissions.len);
        defer flow.gpa.free(lanes);
        for (normal.trait_bound_admissions, lanes) |state, *pattern| {
            const admission = flow.typing.admission(state);
            std.debug.assert(admission.trait.index() == record.trait and admission.args.len == record.args.len);
            const scope = try self.implementingTraitScope(flow, call.caller, admission.owner, outer, receiver, receiver_type);
            pattern.* = try self.patterns.admitted(flow.gpa, .{ .context = call.caller, .environment = scope.environment, .secondary = scope.secondary, .logical = scope.logical, .receiver = receiver, .receiver_type = receiver_type, .state = state, .ordinal = ordinal });
        }
        const pattern = try self.patterns.joined(flow.gpa, lanes);
        try self.call_trait_arguments.put(flow.gpa, key, pattern);
        return pattern;
    }

    fn projectImplementationPattern(self: *RequestTypeUses, flow: *RequestFlow, base_type: TypeId, base_pattern: Id, path: []const types_mod.ImplementationParameters.Step) !Id {
        const view = flow.out.pool.view();
        var ty = base_type;
        var pattern = base_pattern;
        for (path) |step| {
            switch (typeOriginProjection(step)) {
                .project => |component| pattern = try self.patterns.projected(flow.gpa, pattern, ty, component),
                .transparent => {},
                .unsupported => return .ordinary,
            }
            ty = step.child(&view, ty) orelse .poison;
        }
        return pattern;
    }

    fn seedImplementationArgument(self: *RequestTypeUses, flow: *RequestFlow, call: RequestFlow.Call, parameter: RepresentationFacts.TypeParameterKey, actual: RequestValues.ValueId) !void {
        const ast = &flow.program.ast;
        const target_key = flow.out.builder.instances.items[call.logical.index()].key;
        const target = sourceBody(ast, flow.resolution, flow.typing, target_key) orelse return;
        const function_value = flow.typing.call_index.functionValueOf(flow.typing, call.sourceExpression().?);
        const record: ?types_mod.CallImpl = if (call.protocol != null) null else (if (function_value) |value| value.implementation else flow.typing.call_index.callOf(flow.typing, call.sourceExpression().?).?.selection.implementation);
        if (record == null and call.protocol == null) return;
        const logical = try self.bodyScope(flow, call.caller);
        const receiver_type = if (call.protocol) |protocol| protocol.receiver else try self.resolveType(flow, logical, record.?.self_ty);
        const postfix = if (call.protocol != null) true else selected: {
            const source_expression = if (function_value != null) call.sourceExpression().? else ast.call(call.sourceExpression().?).callee;
            const callee = typecheck.postfixSelection(ast, source_expression);
            break :selected function_value == null and typecheck.isPostfixCallee(ast, flow.resolution, callee);
        };
        const receiver = if (postfix) Id.ordinary else try self.staticReceiverPattern(flow, call);
        const parameters = typecheck.bodyParametersOf(ast, flow.resolution, flow.typing, target.decl);
        if (parameters.provided) {
            if (record != null and parameter.owner == parameters.owner and parameter.ordinal < record.?.args.len) {
                const pattern = try self.callTraitArgument(flow, call, record.?, parameter.ordinal, receiver, receiver_type);
                try flow.values.seedAt(flow, actual, pattern, call.caller, if (parameter.kind == .construction) .construction else .written);
            } else if (parameter.owner == target.decl and parameter.ordinal == ast.declTypeParams(target.decl).len) {
                if (postfix) {
                    std.debug.assert(call.arguments.len != 0);
                    try flow.values.transport(flow, flow.values.by_fact.get(call.arguments[0]).?, actual);
                } else try flow.values.seedAt(flow, actual, receiver, call.caller, if (parameter.kind == .construction) .construction else .written);
            }
            return;
        }
        const id = flow.typing.implementationIdOf(target.decl) orelse return;
        if (flow.typing.implementations[id.index()].decl != parameter.owner) return;
        const view = flow.out.pool.view();
        // Copy the small view before an associated argument can insert another
        // cached implementation. Its owned origin/path runs remain stable.
        const origins = (try self.implementation_origins.get(flow.gpa, &view, view.implementations, id)).*;
        if (parameter.ordinal == origins.origins.len) {
            if (postfix) {
                std.debug.assert(call.arguments.len != 0);
                try flow.values.transport(flow, flow.values.by_fact.get(call.arguments[0]).?, actual);
            } else try flow.values.seedAt(flow, actual, receiver, call.caller, if (parameter.kind == .construction) .construction else .written);
            return;
        }
        if (parameter.ordinal >= origins.origins.len) return;
        const origin = origins.origins[parameter.ordinal] orelse return;
        const path = origins.path(origin);
        if (origin.root == .receiver and postfix) {
            std.debug.assert(call.arguments.len != 0);
            var value = flow.values.by_fact.get(call.arguments[0]).?;
            for (path) |step| switch (typeOriginProjection(step)) {
                .project => |component| value = try flow.values.project(flow, value, component),
                .transparent => {},
                .unsupported => return,
            };
            try flow.values.transport(flow, value, actual);
            return;
        }
        const base_pattern = switch (origin.root) {
            .receiver => receiver,
            .argument => |ordinal| if (record) |selected| try self.callTraitArgument(flow, call, selected, ordinal, receiver, receiver_type) else @panic("compiler defect: parameterless iterator protocol has a trait argument origin"),
        };
        const base_type = switch (origin.root) {
            .receiver => receiver_type,
            .argument => |ordinal| try self.resolveType(flow, logical, record.?.args[ordinal]),
        };
        const pattern = try self.projectImplementationPattern(flow, base_type, base_pattern, path);
        try flow.values.seedAt(flow, actual, pattern, call.caller, if (parameter.kind == .construction) .construction else .written);
    }

    /// Intern before following incoming edges. Recursive/diamond admissions
    /// therefore share one port per context/environment/state/ordinal instead
    /// of expanding source routes or nested substitution environments.
    fn admissionValue(self: *RequestTypeUses, flow: *RequestFlow, key: RequestPatterns.Admission, ty: TypeId) !RequestValueId {
        const entry = try self.admission_values.getOrPut(flow.gpa, key);
        if (entry.found_existing) {
            std.debug.assert(RequestValues.ordinaryType(flow, flow.values.typeOf(entry.value_ptr.*)) == RequestValues.ordinaryType(flow, ty));
            return entry.value_ptr.*;
        }
        errdefer _ = self.admission_values.remove(key);
        const value = try flow.values.add(flow, ty, false);
        try self.pending_admissions.append(flow.gpa, key);
        entry.value_ptr.* = value;
        return value;
    }

    fn admissionEnvironment(self: *RequestTypeUses, flow: *RequestFlow, key: RequestPatterns.Admission, parent_id: types_mod.BoundAdmissionId) !Scope {
        const identity: AdmissionEnvironment = .{ .context = key.context, .environment = key.environment, .secondary = key.secondary, .logical = key.logical, .receiver = key.receiver, .receiver_type = key.receiver_type, .state = parent_id };
        if (self.admission_environments.get(identity)) |known| return known;
        const parent = flow.typing.admission(parent_id);
        const arguments = try flow.gpa.alloc(Id, parent.args.len + 1);
        defer flow.gpa.free(arguments);
        for (parent.args, 0..) |_, ordinal| {
            var source = key;
            source.state = parent_id;
            source.ordinal = @intCast(ordinal);
            arguments[ordinal] = try self.patterns.admitted(flow.gpa, source);
        }
        arguments[parent.args.len] = key.receiver;
        const environment = try self.patterns.nominal(flow.gpa, parent.trait, arguments);
        const semantic = try flow.gpa.alloc(TypeId, parent.args.len + 1);
        defer flow.gpa.free(semantic);
        for (parent.args, 0..) |ty, ordinal| semantic[ordinal] = try self.resolveType(flow, key.logical, ty);
        semantic[parent.args.len] = key.receiver_type;
        const logical = try self.logical_scopes.intern(flow.gpa, .{ .decl = parent.trait, .args = semantic, .self_ty = key.receiver_type });
        const scope: Scope = .{ .environment = environment, .logical = logical };
        try self.admission_environments.put(flow.gpa, identity, scope);
        return scope;
    }

    fn closeAdmission(self: *RequestTypeUses, flow: *RequestFlow) !void {
        const key = self.pending_admissions.items[self.admission_cursor];
        self.admission_cursor += 1;
        if (flow.outsideRequestSources(key.context)) return;
        const target = self.admission_values.get(key).?;
        const state = flow.typing.admission(key.state);
        const ast = &flow.program.ast;
        for (flow.typing.admissionInputs(key.state)) |input| {
            const recipe = switch (input.source) {
                .root => |root| root.written,
                .inherited => |edge| edge.written,
            };
            const within = switch (input.source) {
                .root => |root| root.within,
                .inherited => |edge| edge.within,
            };
            std.debug.assert(recipe.kind == .named);
            // Trait bounds have no default/inferred parameter language. The
            // producer retained the exact accepted positional arguments.
            const references = ast.typeArgs(recipe.named.args);
            std.debug.assert(references.len == state.args.len and key.ordinal < references.len);
            var scope: Scope = .{ .environment = key.environment, .secondary = key.secondary, .logical = key.logical };
            if (input.source == .inherited) scope = try self.admissionEnvironment(flow, key, input.source.inherited.from);
            const pattern = try self.readWithin(flow, references[key.ordinal], within, scope, key.context);
            try flow.values.seed(flow, target, pattern, key.context);
        }
    }

    /// Written binding/parameter annotations have one syntax lookup. Callers
    /// supply their current closed lexical scope; no value mode is inferred.
    fn bindingPattern(self: *RequestTypeUses, flow: *RequestFlow, binding: BindingId, within: DeclId, context: InstanceId) !Id {
        const written = bindingReference(flow, binding, within) orelse return .ordinary;
        return self.read(flow, written.reference, written.within, .ordinary, context);
    }

    fn bindingReference(flow: *RequestFlow, binding: BindingId, within: DeclId) ?types_mod.TypeApplication.Argument {
        if (binding == .none) return null;
        const ast = &flow.program.ast;
        const statement = flow.resolution.stmtOf(binding);
        if (statement != .none) return .{ .reference = ast.stmtData(statement).annotation, .within = within, .origin = .supplied };
        if (flow.resolution.kindOf(binding) != .parameter) return null;
        const owner = flow.resolution.parameterOwner(binding);
        const parameters = switch (owner) {
            .declaration => |declaration| ast.declParams(declaration),
            .closure => |closure| ast.lambda(flow.resolution.closures.exprOf(closure)).params,
        };
        const ordinal = flow.resolution.paramIndexOf(binding);
        if (ordinal >= parameters.len) return null;
        const lexical = switch (owner) {
            .declaration => |declaration| declaration,
            .closure => |closure| flow.typing.closureOf(closure).enclosing,
        };
        return .{ .reference = parameters[ordinal].written, .within = lexical, .origin = .supplied };
    }

    fn bodyScope(self: *RequestTypeUses, flow: *RequestFlow, context: InstanceId) !RequestLogicalScopes.Id {
        if (self.body_scopes.get(context)) |known| return known;
        const key = flow.out.builder.instances.items[context.index()].key;
        const source = sourceBody(&flow.program.ast, flow.resolution, flow.typing, key).?;
        const parameters = typecheck.bodyParametersOf(&flow.program.ast, flow.resolution, flow.typing, source.decl);
        const instance = try parameters.instantiation(flow.gpa, key.body, source.decl, key.args, key.self_ty, key.impl_args);
        defer flow.gpa.free(instance.args);
        const logical = try self.logical_scopes.intern(flow.gpa, instance);
        try self.body_scopes.put(flow.gpa, context, logical);
        return logical;
    }

    fn resolveType(self: *RequestTypeUses, flow: *RequestFlow, logical: RequestLogicalScopes.Id, ty: TypeId) !TypeId {
        return self.logical_scopes.get(logical).through(&flow.out.pool, ty);
    }

    fn parameterWithin(self: *RequestTypeUses, flow: *RequestFlow, environment: Id, secondary: Id, key: RepresentationFacts.TypeParameterKey) !Id {
        return self.patternParameter(environment, key) orelse
            self.patternParameter(secondary, key) orelse
            try self.patterns.parameter(flow.gpa, key);
    }

    fn patternParameter(self: *RequestTypeUses, environment: Id, key: RepresentationFacts.TypeParameterKey) ?Id {
        if (environment == .ordinary) return null;
        const at = @intFromEnum(environment) - 1;
        if (self.patterns.nodes.items(.declaration)[at] != key.owner) return null;
        const arguments = self.patterns.nodes.items(.arguments)[at];
        return if (key.ordinal < arguments.len) arguments[key.ordinal] else null;
    }

    /// Select canonical retained source rows once per original subject/scope.
    /// Patterns stay creation-specific and are never cached in this index.
    fn contextualCallableSources(self: *RequestTypeUses, flow: *RequestFlow, owner: DeclId, subject: TypeId) !ContextualCallableSources {
        const key: ContextualCallableKey = .{ .owner = owner, .subject = subject };
        const entry = try self.contextual_callable_sources.getOrPut(flow.gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.contextual_callable_sources.remove(key);
        const signature = flow.typing.contextual_constraints.singleCallable(owner, subject) orelse {
            entry.value_ptr.* = .{};
            return entry.value_ptr.*;
        };
        var owners: std.ArrayList(types_mod.BoundAdmissionOwner) = .empty;
        defer owners.deinit(flow.gpa);
        var seen: std.AutoHashMapUnmanaged(types_mod.BoundAdmissionOwner, void) = .empty;
        defer seen.deinit(flow.gpa);
        var complete = true;
        var constraints = flow.typing.contextual_constraints.on(owner, subject);
        while (constraints.next()) |constraint| {
            var carries = false;
            for (constraint.demand.callables) |held| carries = carries or held == signature;
            if (!carries) continue;
            const source = constraint.admission_source orelse {
                complete = false;
                continue;
            };
            if ((try seen.getOrPut(flow.gpa, source)).found_existing) continue;
            try owners.append(flow.gpa, source);
        }
        entry.value_ptr.* = .{ .signature = signature, .owners = try owners.toOwnedSlice(flow.gpa), .complete = complete };
        return entry.value_ptr.*;
    }

    /// Consume the callable family already selected by checking. Every
    /// authored source contributes; erased signature equality is not a request.
    fn callableBoundPattern(self: *RequestTypeUses, flow: *RequestFlow, owner: types_mod.BoundAdmissionOwner, signature: TypeId, scope: Scope, receiver: Id, receiver_type: TypeId, context: InstanceId) !?Id {
        const sources = flow.typing.callableBoundSourcesOf(owner);
        if (sources.len == 0) return null;
        var patterns: std.ArrayList(Id) = .empty;
        defer patterns.deinit(flow.gpa);
        for (sources) |source| {
            if (source.signature != signature) continue;
            var selected_scope = scope;
            if (source.via) |admission| selected_scope = try self.admissionEnvironment(flow, .{
                .context = context,
                .environment = scope.environment,
                .secondary = scope.secondary,
                .logical = scope.logical,
                .receiver = receiver,
                .receiver_type = receiver_type,
                .state = admission,
                .ordinal = 0,
            }, admission);
            const written = switch (source.written.kind) {
                .callable => flow.program.ast.callableRef(source.written.callable),
                // Resolution and TypeApplication have already selected this
                // alias at its final name token, including qualified names.
                .named => node.TypeRef{ .kind = .named, .at = source.written.named.name, .name = source.written.named.name, .args = source.written.named.args },
            };
            const pattern = try self.readWithin(flow, written, source.within, selected_scope, context);
            try patterns.append(flow.gpa, pattern);
        }
        return self.joinCallablePatterns(flow, patterns.items);
    }

    fn joinCallablePatterns(self: *RequestTypeUses, flow: *RequestFlow, patterns: []const Id) !?Id {
        var count: ?usize = null;
        for (patterns) |pattern| if (pattern != .ordinary) {
            const ordinal = @intFromEnum(pattern) - 1;
            if (self.patterns.nodes.items(.kind)[ordinal] != .callable) return null;
            const length = self.patterns.nodes.items(.arguments)[ordinal].len;
            if (count) |previous| std.debug.assert(previous == length) else count = length;
        };
        if (patterns.len == 0) return null;
        const length = count orelse return Id.ordinary;
        const parts = try flow.gpa.alloc(Id, length);
        defer flow.gpa.free(parts);
        var alternatives: std.ArrayList(Id) = .empty;
        defer alternatives.deinit(flow.gpa);
        for (parts, 0..) |*part, ordinal| {
            alternatives.clearRetainingCapacity();
            for (patterns) |pattern| {
                const value = if (pattern == .ordinary) Id.ordinary else self.patterns.nodes.items(.arguments)[@intFromEnum(pattern) - 1][ordinal];
                try alternatives.append(flow.gpa, value);
            }
            part.* = try self.patterns.joined(flow.gpa, alternatives.items);
        }
        return try self.patterns.callable(flow.gpa, parts);
    }

    fn read(self: *RequestTypeUses, flow: *RequestFlow, written: node.TypeRef, within: DeclId, environment: Id, context: InstanceId) !Id {
        if (!written.wasWritten()) return .ordinary;
        return self.readWithin(flow, written, within, .{ .environment = environment, .logical = try self.bodyScope(flow, context) }, context);
    }

    fn readWithin(self: *RequestTypeUses, flow: *RequestFlow, written: node.TypeRef, within: DeclId, scope: Scope, context: InstanceId) !Id {
        if (!written.wasWritten()) return .ordinary;
        const root: Frame = .{ .written = written, .within = within, .environment = scope.environment, .secondary = scope.secondary, .logical = scope.logical };
        if (self.normalized.get(root.query(context))) |known| return known;

        const ast = &flow.program.ast;
        // Alias and associated-type expansion schedules children on this
        // worklist. Keep only the peak stack capacity across independent roots.
        const pending = &self.read_frames;
        const results = &self.read_results;
        std.debug.assert(pending.items.len == 0 and results.items.len == 0);
        defer pending.clearRetainingCapacity();
        defer results.clearRetainingCapacity();
        try pending.append(flow.gpa, root);
        while (pending.pop()) |frame| {
            const ref = frame.written;
            const query = frame.query(context);
            if (frame.action == .enter) {
                if (self.normalized.get(query)) |known| {
                    try results.append(flow.gpa, known);
                    continue;
                }
                switch (ref.kind) {
                    .borrow, .grouped => {
                        const children = ast.typeArgs(ref.args);
                        std.debug.assert(children.len == 1);
                        var finish = frame;
                        finish.action = .alias;
                        try pending.append(flow.gpa, finish);
                        try pending.append(flow.gpa, .{ .written = children[0], .within = frame.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical });
                        continue;
                    },
                    .array, .tuple => {
                        const children = ast.typeArgs(ref.args);
                        var finish = frame;
                        finish.action = if (ref.kind == .array) .array else .product;
                        finish.start = results.items.len;
                        try pending.append(flow.gpa, finish);
                        var cursor = children.len;
                        while (cursor != 0) {
                            cursor -= 1;
                            try pending.append(flow.gpa, .{ .written = children[cursor], .within = frame.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical });
                        }
                        continue;
                    },
                    .named, .selection => {
                        if (ref.kind == .selection) if (flow.typing.associatedSelectionAt(ref.name)) |selection| {
                            var finish = frame;
                            finish.action = .associated;
                            finish.start = results.items.len;
                            try pending.append(flow.gpa, finish);
                            // The exact admitted source bound supplies trait argument
                            // syntax. The selected logical key is never rematched.
                            if (selection.admissions.len == 0) if (selection.source_bound) |bound| {
                                if (bound.trait == selection.trait and bound.written.kind == .named) {
                                    const arguments = ast.typeArgs(bound.written.named.args);
                                    var cursor = arguments.len;
                                    while (cursor != 0) {
                                        cursor -= 1;
                                        try pending.append(flow.gpa, .{ .written = arguments[cursor], .within = bound.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical });
                                    }
                                }
                            };
                            try pending.append(flow.gpa, .{ .written = ast.selectionBase(ref), .within = frame.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical });
                            continue;
                        };
                        const binding = if (ref.name == .none) .none else flow.resolution.writtenAt(ref.name);
                        if (binding != .none and flow.resolution.kindOf(binding) == .type_parameter) {
                            const key: RepresentationFacts.TypeParameterKey = .{ .owner = flow.resolution.typeParameterOwner(binding), .ordinal = flow.resolution.paramIndexOf(binding) };
                            const value = try self.parameterWithin(flow, frame.environment, frame.secondary, key);
                            try self.normalized.put(flow.gpa, query, value);
                            try results.append(flow.gpa, value);
                            continue;
                        }
                        if (flow.typing.typeApplicationAt(ref.name)) |recipe| {
                            var finish = frame;
                            finish.action = .application;
                            finish.start = results.items.len;
                            finish.declaration = recipe.declaration;
                            finish.alias = ast.declTag(recipe.declaration) == .alias;
                            try pending.append(flow.gpa, finish);
                            var cursor = recipe.parameter_count;
                            while (cursor != 0) {
                                cursor -= 1;
                                const argument = recipe.argumentAt(ast, cursor);
                                try pending.append(flow.gpa, .{ .written = argument.reference, .within = argument.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical });
                            }
                            continue;
                        }
                        if (binding != .none and flow.resolution.kindOf(binding) == .type_alias) {
                            var finish = frame;
                            finish.action = .alias;
                            try pending.append(flow.gpa, finish);
                            const declaration = flow.resolution.declaredBy(binding);
                            std.debug.assert(ast.declTypeParams(declaration).len == 0);
                            const logical = try self.logical_scopes.intern(flow.gpa, .{ .decl = declaration });
                            try pending.append(flow.gpa, .{ .written = ast.declReturnRef(declaration), .within = declaration, .environment = .ordinary, .logical = logical });
                            continue;
                        }
                        // Synthetic lexical parameters such as signature Self
                        // have no resolver binding. Checking retains their source
                        // identity separately from context-selected logical types.
                        if (binding == .none and ref.kind == .named) if (flow.typing.writtenParameterSource(ref.name, frame.within)) |parameter| {
                            const key: RepresentationFacts.TypeParameterKey = .{ .owner = parameter.owner, .ordinal = parameter.ordinal };
                            const value = try self.parameterWithin(flow, frame.environment, frame.secondary, key);
                            try self.normalized.put(flow.gpa, query, value);
                            try results.append(flow.gpa, value);
                            continue;
                        };
                        const value = if (binding != .none and flow.resolution.kindOf(binding) == .declared_type)
                            try self.patterns.nominalRequest(flow.gpa, flow.resolution.declaredBy(binding), &.{}, ref.simd)
                        else
                            Id.ordinary;
                        try self.normalized.put(flow.gpa, query, value);
                        try results.append(flow.gpa, value);
                        continue;
                    },
                    .callable => {
                        const signature = ast.callableType(ref);
                        var finish = frame;
                        finish.action = .callable;
                        finish.start = results.items.len;
                        try pending.append(flow.gpa, finish);
                        // The stack evaluates parameters in source order, then
                        // the result, under exactly this accepted lexical scope.
                        try pending.append(flow.gpa, .{ .written = signature.result, .within = frame.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical });
                        var cursor = signature.params.end;
                        while (cursor != signature.params.start) {
                            cursor -= 1;
                            try pending.append(flow.gpa, .{ .written = ast.params[cursor].written, .within = frame.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical });
                        }
                        continue;
                    },
                    .length_argument => {
                        try self.normalized.put(flow.gpa, query, .ordinary);
                        try results.append(flow.gpa, .ordinary);
                        continue;
                    },
                }
            }
            const value = switch (frame.action) {
                .enter => unreachable,
                .alias => alias: {
                    const target = results.pop().?;
                    if (!ref.simd or (ref.kind != .named and ref.kind != .selection))
                        break :alias target;
                    if (target != .ordinary) {
                        const ordinal = @intFromEnum(target) - 1;
                        if (self.patterns.nodes.items(.kind)[ordinal] == .nominal)
                            break :alias try self.patterns.nominalRequest(flow.gpa, self.patterns.nodes.items(.declaration)[ordinal], self.patterns.nodes.items(.arguments)[ordinal], true);
                    }
                    const request = try self.patterns.nominalRequest(flow.gpa, .none, &.{}, true);
                    break :alias try self.patterns.joined(flow.gpa, &.{ target, request });
                },
                .array => try self.patterns.array(flow.gpa, ref.simd, results.items[frame.start]),
                .product => try self.patterns.nominal(flow.gpa, .none, results.items[frame.start..]),
                .callable => try self.patterns.callable(flow.gpa, results.items[frame.start..]),
                .implementing_scope => {
                    const binding = frame.implementing_binding.?;
                    const bound_scope = try self.finishImplementingTraitScope(flow, binding, results.items[frame.auxiliary_start..]);
                    results.shrinkRetainingCapacity(frame.auxiliary_start);
                    var finish = frame;
                    finish.action = .associated;
                    finish.implementing_binding = null;
                    finish.implementing_scope = .{ .trait = binding.key.trait, .scope = bound_scope };
                    try pending.append(flow.gpa, finish);
                    continue;
                },
                .associated => {
                    const selection = flow.typing.associatedSelectionAt(ref.name).?;
                    const outer: Scope = .{ .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical };
                    var trait_scope = frame.implementing_scope;
                    if (trait_scope == null) {
                        const receiver_type = try self.resolveType(flow, frame.logical, selection.receiver);
                        var scheduled = false;
                        for (selection.admissions) |state| {
                            const owner = flow.typing.admission(state).owner;
                            const binding = self.implementingTraitBinding(flow, context, owner, outer, results.items[frame.start], receiver_type) orelse continue;
                            if (self.implementing_traits.get(binding.key)) |cached_scope| {
                                trait_scope = .{ .trait = binding.key.trait, .scope = cached_scope };
                                break;
                            }
                            var finish = frame;
                            finish.action = .implementing_scope;
                            finish.auxiliary_start = results.items.len;
                            finish.implementing_binding = binding;
                            try pending.append(flow.gpa, finish);
                            const implementation = flow.typing.implementations[binding.implementation.index()];
                            const trait_arguments = ast.typeArgs(ast.declTraitArgs(implementation.decl));
                            std.debug.assert(trait_arguments.len == implementation.args.len);
                            var cursor = trait_arguments.len;
                            while (cursor != 0) {
                                cursor -= 1;
                                try pending.append(flow.gpa, .{ .written = trait_arguments[cursor], .within = implementation.decl, .environment = outer.environment, .secondary = outer.secondary, .logical = outer.logical });
                            }
                            scheduled = true;
                            break;
                        }
                        if (scheduled) continue;
                    }
                    const selected = try self.associated(flow, context, selection, results.items[frame.start..], outer, trait_scope);
                    results.shrinkRetainingCapacity(frame.start);
                    if (selected) |body| {
                        var finish = frame;
                        finish.action = .alias;
                        try pending.append(flow.gpa, finish);
                        try pending.append(flow.gpa, .{ .written = ast.declReturnRef(body.declaration), .within = body.declaration, .environment = body.environment, .secondary = body.secondary, .logical = body.logical });
                        continue;
                    }
                    try self.normalized.put(flow.gpa, query, .ordinary);
                    try results.append(flow.gpa, .ordinary);
                    continue;
                },
                .application => application: {
                    const environment_id = try self.patterns.nominalRequest(flow.gpa, frame.declaration, results.items[frame.start..], ref.simd);
                    results.shrinkRetainingCapacity(frame.start);
                    if (!frame.alias) break :application environment_id;
                    const accepted = flow.typing.typeApplicationArgumentsAt(ref.name).?;
                    std.debug.assert(accepted.len == ast.declTypeParams(frame.declaration).len);
                    const arguments = try flow.gpa.alloc(TypeId, accepted.len);
                    defer flow.gpa.free(arguments);
                    for (accepted, arguments) |argument, *actual| actual.* = try self.resolveType(flow, frame.logical, argument);
                    const logical = try self.logical_scopes.intern(flow.gpa, .{ .decl = frame.declaration, .args = arguments });
                    var finish = frame;
                    finish.action = .alias;
                    try pending.append(flow.gpa, finish);
                    try pending.append(flow.gpa, .{ .written = ast.declReturnRef(frame.declaration), .within = frame.declaration, .environment = environment_id, .logical = logical });
                    continue;
                },
            };
            if (frame.action == .array or frame.action == .product or frame.action == .callable) results.shrinkRetainingCapacity(frame.start);
            try self.normalized.put(flow.gpa, query, value);
            try results.append(flow.gpa, value);
        }
        std.debug.assert(results.items.len == 1);
        return results.items[0];
    }
};

const RequestValueId = enum(u32) {
    _,
    fn index(self: RequestValueId) usize {
        return @intFromEnum(self);
    }
};

/// Ancestor identity is local to one value path. Equal semantic types on
/// unrelated roots/siblings do not identify request values or their modes.
const ProjectionAncestry = struct {
    const Key = struct { ty: TypeId, incoming: ComponentProjection };
    const KeyId = enum(u32) { _ };
    const Map = RepresentationFacts.VersionMap(KeyId, RequestValueId);
    const Root = Map.Root;
    gpa: std.mem.Allocator,
    keys: std.AutoHashMapUnmanaged(Key, KeyId) = .empty,
    values: Map,
    probes: usize = 0,
    queries: usize = 0,

    fn init(gpa: std.mem.Allocator) ProjectionAncestry {
        return .{ .gpa = gpa, .values = Map.init(gpa) };
    }

    fn deinit(self: *ProjectionAncestry) void {
        self.keys.deinit(self.gpa);
        self.values.deinit();
    }

    fn find(self: *ProjectionAncestry, root: Root, key: Key) ?RequestValueId {
        self.queries += 1;
        self.probes += 1;
        const id = self.keys.get(key) orelse return null;
        const before = self.values.visits;
        defer self.probes += self.values.visits - before;
        return self.values.get(root, id);
    }

    fn extend(self: *ProjectionAncestry, root: Root, key: Key, value: RequestValueId) !Root {
        self.probes += 1;
        const entry = try self.keys.getOrPut(self.gpa, key);
        errdefer if (!entry.found_existing) {
            _ = self.keys.remove(key);
        };
        if (!entry.found_existing) entry.value_ptr.* = @enumFromInt(self.keys.count() - 1);
        const before = self.values.visits;
        defer self.probes += self.values.visits - before;
        return self.values.put(root, entry.value_ptr.*, value);
    }
};

/// Producer-only request values. Projection demand propagates through indexed
/// transport edges; semantic types/layouts are read from the existing pool.
/// Nothing here changes a TypeId or copies runtime storage.
const RequestValues = struct {
    const ValueId = RequestValueId;
    const Key = ComponentProjection;
    const Seed = struct {
        const Kind = enum { written, construction };
        pattern: RequestPatterns.Id,
        context: InstanceId,
        kind: @This().Kind = .written,
    };
    const ChildId = enum(u32) {
        none = std.math.maxInt(u32),
        _,
        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const ChildMap = struct {
        values: *const RequestValues,
        value: ValueId,
        const Entry = struct { key_ptr: *const Key, value_ptr: *const ValueId };
        const Iterator = struct {
            values: *const RequestValues,
            next_child: ChildId,
            fn next(self: *@This()) ?Entry {
                if (self.next_child == .none) return null;
                const index = self.next_child.index();
                const row = self.values.projection_progress.items(.progress)[index];
                self.next_child = row.next_child;
                return .{ .key_ptr = &self.values.projection_progress.items(.projection)[index].key, .value_ptr = &self.values.projection_progress.items(.progress)[index].child };
            }
        };
        const ValueIterator = struct {
            entries: Iterator,
            fn next(self: *@This()) ?*const ValueId {
                return if (self.entries.next()) |entry| entry.value_ptr else null;
            }
        };
        fn get(self: @This(), key: Key) ?ValueId {
            const result = self.lookup(key);
            return switch (result) {
                .found => |id| self.values.projection_progress.items(.progress)[id.index()].child,
                .missing => null,
            };
        }

        const Lookup = union(enum) { found: ChildId, missing: ChildId };

        // The newest four children already form a local index. Only children
        // displaced from that prefix need a hash entry. A probe has a fixed
        // bound independent of the actual number of fields or type arguments.
        fn lookup(self: @This(), key: Key) Lookup {
            var id = self.iterator().next_child;
            const rows = self.values.projection_progress;
            const projections = rows.items(.projection);
            const progress = rows.items(.progress);
            var displaced: ChildId = .none;
            for (0..4) |_| {
                if (id == .none) return .{ .missing = .none };
                if (std.meta.eql(projections[id.index()].key, key)) return .{ .found = id };
                displaced = id;
                id = progress[id.index()].next_child;
            }
            if (id != .none) {
                if (self.values.older_children.get(.{ .value = self.value, .key = key })) |found|
                    return .{ .found = found };
            }
            return .{ .missing = displaced };
        }
        fn iterator(self: @This()) Iterator {
            const topology = self.values.nodes.items(.topology)[self.value.index()];
            return .{ .values = self.values, .next_child = if (topology == .none) .none else self.values.topologies.items(.first_child)[topology.index()] };
        }
        fn valueIterator(self: @This()) ValueIterator {
            return .{ .entries = self.iterator() };
        }
    };
    const EdgeId = enum(u32) {
        none = std.math.maxInt(u32),
        _,
        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const EdgeLinks = struct { source_next: EdgeId = .none, destination_next: EdgeId = .none };
    const TopologyId = enum(u32) {
        none = std.math.maxInt(u32),
        _,
        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const Node = struct { ty: TypeId, fact: RepresentationFacts.FactId, topology: TopologyId = .none };
    const SeedId = enum(u32) {
        none = std.math.maxInt(u32),
        _,
        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const SeedRow = struct { seed: Seed, next: SeedId = .none };
    const Topology = struct {
        ancestry: ProjectionAncestry.Root = .empty,
        first_child: ChildId = .none,
        first_incident: EdgeId = .none,
        last_incident: EdgeId = .none,
        incident_count: u32 = 0,
        first_seed: SeedId = .none,
        last_seed: SeedId = .none,
    };
    const Edge = struct { source: ValueId, destination: ValueId, modes: bool, projected_modes: bool, blocked: ?Key, backward_demand: bool, body: InstanceId = .none, filter: enum { all, type_arguments, creator_result } = .all };
    const Projection = struct { value: ValueId, key: Key };
    // The closure worklist probes these tables for every incident edge,
    // including hits. Hash only the active payload and the typed ordinals
    // in one pass, without reading padding or inactive union storage.
    fn projectionWords(key: ?Key) [3]u32 {
        const projection = key orelse return .{ 0, 0, 0 };
        const tag = @as(u32, @intFromEnum(std.meta.activeTag(projection))) + 1;
        return switch (projection) {
            .element, .creator_result => .{ tag, 0, 0 },
            .field => |field| .{ tag, @intFromEnum(field), 0 },
            .type_argument => |ordinal| .{ tag, ordinal, 0 },
            .payload => |part| .{ tag, @intFromEnum(part.variant), part.index },
        };
    }

    const ProjectionContext = struct {
        pub fn hash(_: @This(), entry: Projection) u32 {
            const words = [1]u32{@intFromEnum(entry.value)} ++ projectionWords(entry.key);
            return @truncate(std.hash.Wyhash.hash(0, std.mem.asBytes(&words)));
        }

        pub fn eql(_: @This(), a: Projection, b: Projection, _: usize) bool {
            return a.value == b.value and std.meta.eql(a.key, b.key);
        }
    };

    const EdgeContext = struct {
        pub fn hash(_: @This(), edge: Edge) u32 {
            const words = [7]u32{
                @intFromEnum(edge.source),
                @intFromEnum(edge.destination),
                @intFromEnum(edge.body),
                @intFromEnum(edge.filter),
                @intFromBool(edge.modes),
                @intFromBool(edge.projected_modes),
                @intFromBool(edge.backward_demand),
            } ++ projectionWords(edge.blocked);
            return @truncate(std.hash.Wyhash.hash(0, std.mem.asBytes(&words)));
        }

        pub fn eql(_: @This(), a: Edge, b: Edge, _: usize) bool {
            return std.meta.eql(a, b);
        }
    };

    // One cursor per demanded child, sized by actual projection keys. Child
    // identities and incident edge runs are append-only; new seeds still
    // schedule seedChild even when there are no new incident edges.
    const ProjectionProgress = struct {
        child: ValueId,
        next_child: ChildId = .none,
        queued: bool = false,
        last_edge: EdgeId = .none,
        last_seed: SeedId = .none,
    };
    // Facts are dense ordinals in the one graph owned by this flow. Some
    // nodes are implications without a runtime value, so keep holes explicit.
    // A projection can ask for the same fact many times during closure.
    const FactIndex = struct {
        const absent: ValueId = @enumFromInt(std.math.maxInt(u32));
        rows: std.ArrayList(ValueId) = .empty,

        fn get(self: *const @This(), fact: RepresentationFacts.FactId) ?ValueId {
            const index = fact.index();
            if (index >= self.rows.items.len) return null;
            const id = self.rows.items[index];
            return if (id == absent) null else id;
        }

        fn put(self: *@This(), gpa: std.mem.Allocator, fact: RepresentationFacts.FactId, id: ValueId) !void {
            const index: usize = fact.index();
            if (index >= self.rows.items.len) {
                const old = self.rows.items.len;
                try self.rows.resize(gpa, index + 1);
                @memset(self.rows.items[old..], absent);
            }
            std.debug.assert(id != absent and self.rows.items[index] == absent);
            self.rows.items[index] = id;
        }

        fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
            self.rows.deinit(gpa);
        }
    };
    // A source projection observes a referent owned by its exact recipe,
    // logical context and seed kind. Observers keep separate value facts.
    projection_inputs: std.AutoHashMapUnmanaged(Seed, ValueId) = .empty,
    projection_progress: std.MultiArrayList(struct { projection: Projection, progress: ProjectionProgress }) = .empty,
    older_children: std.array_hash_map.Custom(Projection, ChildId, ProjectionContext, true) = .empty,
    by_fact: FactIndex = .{},
    nodes: std.MultiArrayList(Node) = .empty,
    topologies: std.MultiArrayList(Topology) = .empty,
    // Most projected values have one seed. A single indexed store avoids a
    // separately allocated, over-reserved list for each of those values.
    seeds: std.ArrayList(SeedRow) = .empty,
    // Append-only entries give each edge its incident-list index and store
    // the deduplication key in the same dense allocation.
    edges: std.array_hash_map.Custom(Edge, EdgeLinks, EdgeContext, true) = .empty,
    // Projection rows are append-only. A queued child ID survives table
    // growth and avoids hashing the same projection again during replay.
    pending: std.ArrayList(ChildId) = .empty,
    cursor: usize = 0,
    ancestry: ?ProjectionAncestry = null,
    shape_work: if (@import("builtin").is_test) struct {
        projection_events: usize = 0,
        incident_visits: usize = 0,
        seed_visits: usize = 0,
        max_degree: usize = 0,
    } else void = if (@import("builtin").is_test) .{} else {},

    fn deinit(self: *RequestValues, gpa: std.mem.Allocator) void {
        if (self.ancestry) |*ancestry| ancestry.deinit();
        self.seeds.deinit(gpa);
        self.by_fact.deinit(gpa);
        self.topologies.deinit(gpa);
        self.nodes.deinit(gpa);
        self.edges.deinit(gpa);
        self.pending.deinit(gpa);
        self.projection_inputs.deinit(gpa);
        self.older_children.deinit(gpa);
        self.projection_progress.deinit(gpa);
    }

    fn ensureTopology(self: *RequestValues, gpa: std.mem.Allocator, value: ValueId) !TopologyId {
        const known = self.nodes.items(.topology)[value.index()];
        if (known != .none) return known;
        const id: TopologyId = @enumFromInt(self.topologies.len);
        try self.topologies.append(gpa, .{});
        self.nodes.items(.topology)[value.index()] = id;
        return id;
    }
    fn childMap(self: *const RequestValues, value: ValueId) ChildMap {
        return .{ .values = self, .value = value };
    }
    fn linkChild(self: *RequestValues, gpa: std.mem.Allocator, id: ChildId, child: ValueId, displaced: ChildId) !void {
        const parent = self.projection_progress.items(.projection)[id.index()].value;
        const topology = try self.ensureTopology(gpa, parent);
        // Publish the new head only once the outgoing fourth child has a
        // durable lookup entry. On allocation failure the old prefix stands.
        if (displaced != .none) {
            const older = self.projection_progress.items(.projection)[displaced.index()];
            try self.older_children.putNoClobber(gpa, older, displaced);
        }
        const first = &self.topologies.items(.first_child)[topology.index()];
        self.projection_progress.items(.progress)[id.index()] = .{ .child = child, .next_child = first.* };
        first.* = id;
    }
    fn putChild(self: *RequestValues, gpa: std.mem.Allocator, value: ValueId, key: Key, child: ValueId) !void {
        const displaced = switch (self.childMap(value).lookup(key)) {
            .found => |id| {
                std.debug.assert(self.projection_progress.items(.progress)[id.index()].child == child);
                return;
            },
            .missing => |id| id,
        };
        const id: ChildId = @enumFromInt(self.projection_progress.len);
        try self.projection_progress.append(gpa, .{ .projection = .{ .value = value, .key = key }, .progress = undefined });
        errdefer _ = self.projection_progress.pop();
        try self.linkChild(gpa, id, child, displaced);
    }
    fn firstSeed(self: *const RequestValues, value: ValueId) SeedId {
        const id = self.nodes.items(.topology)[value.index()];
        return if (id == .none) .none else self.topologies.items(.first_seed)[id.index()];
    }
    fn appendSeed(self: *RequestValues, gpa: std.mem.Allocator, value: ValueId, supplied: Seed) !bool {
        var cursor = self.firstSeed(value);
        while (cursor != .none) {
            const row = self.seeds.items[cursor.index()];
            if (std.meta.eql(row.seed, supplied)) return false;
            cursor = row.next;
        }
        const id = try self.ensureTopology(gpa, value);
        const next: SeedId = @enumFromInt(std.math.cast(u32, self.seeds.items.len) orelse return error.OutOfMemory);
        if (next == .none) return error.OutOfMemory;
        try self.seeds.append(gpa, .{ .seed = supplied });
        const previous = self.topologies.items(.last_seed)[id.index()];
        if (previous == .none) {
            self.topologies.items(.first_seed)[id.index()] = next;
        } else {
            self.seeds.items[previous.index()].next = next;
        }
        self.topologies.items(.last_seed)[id.index()] = next;
        return true;
    }
    fn incidentHead(self: *const RequestValues, value: ValueId) EdgeId {
        const id = self.nodes.items(.topology)[value.index()];
        return if (id == .none) .none else self.topologies.items(.first_incident)[id.index()];
    }
    fn incidentTail(self: *const RequestValues, value: ValueId) EdgeId {
        const id = self.nodes.items(.topology)[value.index()];
        return if (id == .none) .none else self.topologies.items(.last_incident)[id.index()];
    }
    fn incidentCount(self: *const RequestValues, value: ValueId) usize {
        const id = self.nodes.items(.topology)[value.index()];
        return if (id == .none) 0 else self.topologies.items(.incident_count)[id.index()];
    }
    fn nextIncident(self: *const RequestValues, edge: EdgeId, value: ValueId) EdgeId {
        const key = self.edges.keys()[edge.index()];
        const links = self.edges.values()[edge.index()];
        std.debug.assert(key.source == value or key.destination == value);
        return if (key.source == value) links.source_next else links.destination_next;
    }
    fn appendIncident(self: *RequestValues, gpa: std.mem.Allocator, value: ValueId, edge: EdgeId) !void {
        const id = try self.ensureTopology(gpa, value);
        const previous = self.topologies.items(.last_incident)[id.index()];
        std.debug.assert(previous == .none or previous.index() < edge.index());
        if (previous == .none) {
            self.topologies.items(.first_incident)[id.index()] = edge;
        } else {
            const key = self.edges.keys()[previous.index()];
            std.debug.assert(key.source == value or key.destination == value);
            if (key.source == value) self.edges.values()[previous.index()].source_next = edge else self.edges.values()[previous.index()].destination_next = edge;
        }
        self.topologies.items(.last_incident)[id.index()] = edge;
        self.topologies.items(.incident_count)[id.index()] += 1;
    }
    fn ancestryRoot(self: *const RequestValues, value: ValueId) ProjectionAncestry.Root {
        const id = self.nodes.items(.topology)[value.index()];
        return if (id == .none) .empty else self.topologies.items(.ancestry)[id.index()];
    }
    fn setAncestry(self: *RequestValues, gpa: std.mem.Allocator, value: ValueId, root: ProjectionAncestry.Root) !void {
        const id = try self.ensureTopology(gpa, value);
        self.topologies.items(.ancestry)[id.index()] = root;
    }

    /// One projection walk shared by input-port and concrete-key collection.
    /// Only ancestors are excluded: the same value reached through sibling
    /// paths still carries independent positional request provenance.
    const Walk = struct {
        const Frame = struct { value: ValueId, children: ChildMap.Iterator };
        const Entry = struct { value: ValueId, path: []const Key };
        gpa: std.mem.Allocator,
        values: *const RequestValues,
        frames: std.ArrayList(Frame) = .empty,
        active: std.AutoHashMapUnmanaged(ValueId, void) = .empty,
        path: std.ArrayList(Key) = .empty,
        ancestry_probes: usize = 0,

        fn init(gpa: std.mem.Allocator, values: *const RequestValues, root: ValueId) !Walk {
            var self: Walk = .{ .gpa = gpa, .values = values };
            errdefer self.deinit();
            try self.active.put(gpa, root, {});
            try self.frames.append(gpa, .{ .value = root, .children = values.childMap(root).iterator() });
            return self;
        }

        fn deinit(self: *Walk) void {
            self.frames.deinit(self.gpa);
            self.active.deinit(self.gpa);
            self.path.deinit(self.gpa);
        }

        fn next(self: *Walk) !?Entry {
            while (self.frames.items.len != 0) {
                const frame = &self.frames.items[self.frames.items.len - 1];
                if (frame.children.next()) |entry| {
                    const child = entry.value_ptr.*;
                    self.ancestry_probes += 1;
                    if (self.active.contains(child)) continue;
                    try self.path.append(self.gpa, entry.key_ptr.*);
                    try self.active.put(self.gpa, child, {});
                    try self.frames.append(self.gpa, .{ .value = child, .children = self.values.childMap(child).iterator() });
                    return .{ .value = child, .path = self.path.items };
                }
                const leaving = self.frames.pop().?;
                const removed = self.active.remove(leaving.value);
                std.debug.assert(removed);
                if (self.frames.items.len != 0) _ = self.path.pop();
            }
            return null;
        }
    };

    fn ordinaryType(flow: *RequestFlow, ty: TypeId) TypeId {
        var current = ty;
        while (true) switch (flow.out.pool.get(current)) {
            .borrow => |borrow| current = borrow.referent,
            else => return current,
        };
    }

    fn elementType(flow: *RequestFlow, ty: TypeId) ?TypeId {
        const descriptor = flow.out.pool.get(ty);
        if (descriptor == .array) return descriptor.array.element;
        const view = flow.out.pool.view();
        if (view.ownedParts(ty).stored) |stored| return stored;
        return checkedViewElement(flow, ty);
    }

    fn checkedViewElement(flow: *RequestFlow, ty: TypeId) ?TypeId {
        const view = flow.out.pool.view();
        const declaration = view.declOfType(ty) orelse return null;
        // Role identity belongs to checked semantic metadata. The open
        // pool's view carries only the subset needed for layout/ownership.
        if (declaration != flow.typing.raw_accesses.slice and declaration != flow.typing.raw_accesses.view) return null;
        return view.argsOf(view.instanceOf(ty).?)[0];
    }

    fn add(self: *RequestValues, flow: *RequestFlow, ty: TypeId, request: bool) !ValueId {
        return self.attach(flow, try flow.graph().add(request and carriesArray(flow.out.pool, ty)), ty);
    }

    fn attach(self: *RequestValues, flow: *RequestFlow, fact_id: RepresentationFacts.FactId, ty: TypeId) !ValueId {
        if (self.by_fact.get(fact_id)) |known| return known;
        const id: ValueId = @enumFromInt(self.nodes.len);
        try self.nodes.append(flow.gpa, .{ .ty = ty, .fact = fact_id });
        try self.by_fact.put(flow.gpa, fact_id, id);
        return id;
    }

    fn rootFact(self: *const RequestValues, value: ValueId) RepresentationFacts.FactId {
        return self.nodes.items(.fact)[value.index()];
    }

    fn typeOf(self: *const RequestValues, value: ValueId) TypeId {
        return self.nodes.items(.ty)[value.index()];
    }

    fn seed(self: *RequestValues, flow: *RequestFlow, value: ValueId, pattern: RequestPatterns.Id, context: InstanceId) std.mem.Allocator.Error!void {
        return self.seedAt(flow, value, pattern, context, .written);
    }

    fn seedAt(self: *RequestValues, flow: *RequestFlow, value: ValueId, pattern: RequestPatterns.Id, context: InstanceId, kind: Seed.Kind) std.mem.Allocator.Error!void {
        if (flow.outsideRequestSources(context)) return;
        if (pattern == .ordinary) return;
        const supplied: Seed = .{ .pattern = pattern, .context = context, .kind = kind };
        try flow.views.seed(flow.gpa, self.rootFact(value), supplied);
        if (!try self.appendSeed(flow.gpa, value, supplied)) return;
        const patterns = &flow.type_uses.patterns;
        const index = @intFromEnum(pattern) - 1;
        switch (patterns.nodes.items(.kind)[index]) {
            .array, .nominal => if (patterns.nodes.items(.requested)[index]) {
                try flow.graph().connect(try flow.graph().add(true), self.rootFact(value));
            },
            .callable => {},
            .joined => {
                // Copy the owned run: recursive seeding may grow the pattern
                // interner, but never changes this immutable argument slice.
                const inputs = patterns.nodes.items(.arguments)[index];
                for (inputs) |input| try self.seedAt(flow, value, input, context, kind);
            },
            .admission => {
                const key = patterns.nodes.items(.admission)[index];
                std.debug.assert(key.context == context);
                const input = try flow.type_uses.admissionValue(flow, key, self.typeOf(value));
                try self.transport(flow, input, value);
            },
            .projection => {
                const projection = patterns.nodes.items(.projection)[index];
                const parent = self.projection_inputs.get(supplied) orelse fresh: {
                    const key = flow.out.builder.instances.items[context.index()].key;
                    const source = sourceBody(&flow.program.ast, flow.resolution, flow.typing, key).?;
                    const parameters = typecheck.bodyParametersOf(&flow.program.ast, flow.resolution, flow.typing, source.decl);
                    const instance = try parameters.instantiation(flow.gpa, key.body, source.decl, key.args, key.self_ty, key.impl_args);
                    defer flow.gpa.free(instance.args);
                    const root = try self.add(flow, try instance.through(&flow.out.pool, projection.ty), false);
                    // Publish the typed identity before recursive seeding can
                    // observe this same recipe. No map pointer crosses it.
                    try self.projection_inputs.put(flow.gpa, supplied, root);
                    try self.seedAt(flow, root, projection.base, context, kind);
                    break :fresh root;
                };
                const child = try self.project(flow, parent, projection.step);
                try self.transport(flow, child, value);
            },
            .creator_result => {
                const owner = patterns.nodes.items(.creator_owner)[index];
                const input = try flow.creatorResultInput(owner, self.typeOf(value));
                try self.transport(flow, input, value);
            },
            .call_input => {
                var key = patterns.nodes.items(.call_input)[index];
                const input = try flow.callTypeInput(key, self.typeOf(value));
                try self.transport(flow, input, value);
                if (kind == .construction and key.parameter.kind == .written) {
                    key.parameter.kind = .construction;
                    const hint = try flow.callTypeInput(key, self.typeOf(value));
                    try self.transport(flow, hint, value);
                }
            },
            .parameter => {
                const parameter = patterns.nodes.items(.parameter_key)[index];
                const input = try flow.typeInput(context, parameter, self.typeOf(value));
                try self.transport(flow, input, value);
                if (kind == .construction and parameter.kind == .written) {
                    const hint = try flow.constructionInput(context, parameter, self.typeOf(value));
                    try self.transport(flow, hint, value);
                }
            },
        }
        try self.scheduleChildren(flow, value);
    }

    fn seedChild(self: *RequestValues, flow: *RequestFlow, id: ChildId) !void {
        const projection = self.projection_progress.items(.projection)[id.index()];
        const value = projection.value;
        const progress = self.projection_progress.items(.progress)[id.index()];
        const last = self.topologies.items(.last_seed)[self.nodes.items(.topology)[value.index()].index()];
        if (progress.last_seed == last) return;
        // Reserve this prefix before recursion grows the store. A later seed
        // schedules another turn, so each parent seed visits this child once.
        self.projection_progress.items(.progress)[id.index()].last_seed = last;
        var cursor = if (progress.last_seed == .none) self.firstSeed(value) else self.seeds.items[progress.last_seed.index()].next;
        while (cursor != .none) {
            if (@import("builtin").is_test) self.shape_work.seed_visits += 1;
            const row = self.seeds.items[cursor.index()];
            cursor = if (cursor == last) .none else row.next;
            const supplied = row.seed;
            if (flow.outsideRequestSources(supplied.context)) continue;
            const pattern = try childPattern(flow, self.typeOf(value), supplied, projection.key) orelse continue;
            try self.seedAt(flow, progress.child, pattern, supplied.context, supplied.kind);
        }
    }

    fn childPattern(flow: *RequestFlow, parent_ty: TypeId, supplied: Seed, key: Key) !?RequestPatterns.Id {
        if (supplied.pattern == .ordinary) return .ordinary;
        const index = @intFromEnum(supplied.pattern) - 1;
        const patterns = &flow.type_uses.patterns;
        if (key == .creator_result) return patterns.callableResult(supplied.pattern);
        return switch (patterns.nodes.items(.kind)[index]) {
            .parameter, .call_input, .creator_result, .projection, .admission, .joined, .callable => return null,
            .array => if (key == .element) patterns.nodes.items(.element)[index] else .ordinary,
            .nominal => nominal: {
                const declaration = patterns.nodes.items(.declaration)[index];
                if (key == .type_argument) {
                    const arguments = patterns.nodes.items(.arguments)[index];
                    break :nominal if (key.type_argument < arguments.len) arguments[key.type_argument] else .ordinary;
                }
                if (key == .element) {
                    if (elementType(flow, ordinaryType(flow, parent_ty)) == null) break :nominal .ordinary;
                    break :nominal patterns.nodes.items(.arguments)[index][0];
                }
                if (declaration == .none) {
                    if (key != .field) break :nominal .ordinary;
                    const arguments = patterns.nodes.items(.arguments)[index];
                    break :nominal if (key.field.index() < arguments.len) arguments[key.field.index()] else .ordinary;
                }
                const fields = if (key == .payload) payload: {
                    const variants = flow.program.ast.declVariants(declaration);
                    break :payload flow.program.ast.variantFields(variants[@intFromEnum(key.payload.variant)]);
                } else flow.program.ast.declFields(declaration);
                const field = if (key == .payload) key.payload.index else key.field.index();
                if (field >= fields.len) break :nominal .ordinary;
                const parent_type = ordinaryType(flow, parent_ty);
                const view = flow.out.pool.view();
                std.debug.assert(view.declOfType(parent_type) == declaration);
                const arguments = if (view.instanceOf(parent_type)) |actual| view.argsOf(actual) else empty: {
                    std.debug.assert(flow.program.ast.declTypeParams(declaration).len == 0);
                    break :empty &.{};
                };
                const logical = try flow.type_uses.logical_scopes.intern(flow.gpa, .{ .decl = declaration, .args = arguments, .self_ty = parent_type });
                break :nominal try flow.type_uses.readWithin(flow, fields[field].written, declaration, .{ .environment = supplied.pattern, .logical = logical }, supplied.context);
            },
        };
    }

    fn project(self: *RequestValues, flow: *RequestFlow, value: ValueId, key: Key) !ValueId {
        const id = try self.projectRow(flow, value, key);
        return self.projection_progress.items(.progress)[id.index()].child;
    }

    fn projectRow(self: *RequestValues, flow: *RequestFlow, value: ValueId, key: Key) !ChildId {
        // Reserve the row once. Constructing its value only appends facts,
        // values and ancestry. Publish the child before seeding can project
        // other rows and invalidate the map's pointers.
        const displaced = switch (self.childMap(value).lookup(key)) {
            .found => |id| return id,
            .missing => |id| id,
        };
        const id: ChildId = @enumFromInt(self.projection_progress.len);
        try self.projection_progress.append(flow.gpa, .{ .projection = .{ .value = value, .key = key }, .progress = undefined });
        var linked = false;
        errdefer if (!linked) {
            _ = self.projection_progress.pop();
        };
        const parent_type = ordinaryType(flow, self.typeOf(value));
        if (key == .creator_result and flow.out.pool.get(parent_type) == .closure)
            try flow.out.pool.prepareClosureBodySignature(parent_type);
        const pool = flow.out.pool;
        const child_type = switch (key) {
            .field => |ordinal| pool.readFieldType(parent_type, ordinal.index()),
            .creator_result => requestCreatorResult(pool, parent_type) orelse @panic("compiler defect: creator input has no canonical callable signature"),
            .element => elementType(flow, parent_type) orelse @panic("compiler defect: element projection has no checked element"),
            .type_argument => |ordinal| requestTypeArgument(pool, parent_type, ordinal) orelse @panic("compiler defect: missing canonical request type argument"),
            .payload => |part| pool.readVariantFieldType(parent_type, @intFromEnum(part.variant), part.index),
        };
        // Primitive leaves have no legal descendants. Retain their distinct
        // typed value/fact identity without allocating unused ancestry/topology.
        const ordinary_child = ordinaryType(flow, child_type);
        const primitive = ordinary_child == .unit or ordinary_child == .never or ordinary_child == .bool_ or ordinary_child.integerInfo() != null or ordinary_child.isFloat();
        const child = if (primitive) try self.add(flow, child_type, false) else regular: {
            if (self.ancestry == null) self.ancestry = ProjectionAncestry.init(flow.gpa);
            const ancestry = &self.ancestry.?;
            const root = self.ancestryRoot(value);
            const state: ProjectionAncestry.Key = .{ .ty = ordinary_child, .incoming = key };
            if (ancestry.find(root, state)) |known| break :regular known;
            const made = try self.add(flow, child_type, false);
            try self.setAncestry(flow.gpa, made, try ancestry.extend(root, state, made));
            break :regular made;
        };
        try self.linkChild(flow.gpa, id, child, displaced);
        linked = true;
        try self.seedChild(flow, id);
        // Seeding may intern more types. Query the builder by ID after it
        // returns, without holding a snapshot of its backing arrays.
        if (componentReceivesRootRequest(pool, key, child_type))
            try flow.graph().connect(self.rootFact(value), self.rootFact(child));
        try self.schedule(flow, id);
        return id;
    }

    /// Only written formal nominal argument positions constrain lexical
    /// schema ports. Runtime array-root modes remain per-value inputs.
    fn indexFormalSchema(_: *RequestValues, flow: *RequestFlow, root: ValueId, pattern: RequestPatterns.Id, owner: InstanceId, input_ordinal: u32) !void {
        try flow.noteSchemaFormal(owner, .{ .input = input_ordinal, .root = root, .pattern = pattern });
    }

    fn legacyIndexFormalSchema(self: *RequestValues, flow: *RequestFlow, root: ValueId, pattern: RequestPatterns.Id, owner: InstanceId, input_ordinal: u32) !void {
        const State = struct { value: ValueId, pattern: RequestPatterns.Id, schema: bool, path: RequestFlow.SchemaPathId };
        var pending: std.ArrayList(State) = .empty;
        defer pending.deinit(flow.gpa);
        var seen: std.AutoHashMapUnmanaged(State, void) = .empty;
        defer seen.deinit(flow.gpa);
        try pending.append(flow.gpa, .{ .value = root, .pattern = pattern, .schema = false, .path = .root });
        while (pending.pop()) |state| {
            if (@import("builtin").is_test) flow.schema_steps += 1;
            if (state.pattern == .ordinary) continue;
            if ((try seen.getOrPut(flow.gpa, state)).found_existing) continue;
            const index = @intFromEnum(state.pattern) - 1;
            const patterns = &flow.type_uses.patterns;
            switch (patterns.nodes.items(.kind)[index]) {
                .parameter => {
                    const ty = ordinaryType(flow, self.typeOf(state.value));
                    const array = flow.out.pool.get(ty) == .array;
                    const nominal = flow.out.pool.get(ty) == .struct_ or flow.out.pool.get(ty) == .enum_;
                    const closure = flow.out.pool.get(ty) == .closure;
                    if ((!state.schema or !array) and !nominal and !closure) continue;
                    try flow.noteSchemaSource(owner, patterns.nodes.items(.parameter_key)[index], .{
                        .input = input_ordinal,
                        .path = state.path,
                        .arguments_only = !(state.schema and array),
                    });
                },
                .nominal, .joined => {
                    const nominal = patterns.nodes.items(.kind)[index] == .nominal;
                    if (nominal) switch (flow.out.pool.get(ordinaryType(flow, self.typeOf(state.value)))) {
                        .struct_, .enum_ => {},
                        else => continue,
                    };
                    const args = try flow.gpa.dupe(RequestPatterns.Id, patterns.nodes.items(.arguments)[index]);
                    defer flow.gpa.free(args);
                    for (args, 0..) |argument, ordinal| {
                        if (argument == .ordinary) continue;
                        const value = if (nominal) try self.project(flow, state.value, .{ .type_argument = @intCast(ordinal) }) else state.value;
                        const path = if (nominal) try flow.schemaStep(state.path, .{ .type_argument = @intCast(ordinal) }) else state.path;
                        try pending.append(flow.gpa, .{ .value = value, .pattern = argument, .schema = state.schema or nominal, .path = path });
                    }
                },
                // Other source selections keep their canonical existing
                // implementation/admission routes; no type matcher runs here.
                else => {},
            }
        }
    }

    fn transport(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId) !void {
        return self.link(flow, source, destination, true);
    }

    fn link(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId, modes: bool) !void {
        return self.linkBlocked(flow, source, destination, modes, null);
    }

    fn linkBlocked(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId, modes: bool, blocked: ?Key) !void {
        return self.linkEdge(flow, source, destination, modes, modes, blocked, .all, false);
    }

    fn linkKind(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId, modes: bool, blocked: ?Key, filter: @FieldType(Edge, "filter")) !void {
        // Local schema metadata excludes the root but transports requests
        // inside its selected type arguments. This is distinct from a call
        // boundary's shape equation, whose modes require substitution.
        return self.linkEdge(flow, source, destination, modes, modes or filter != .all, blocked, filter, false);
    }

    fn linkShape(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId, filter: @FieldType(Edge, "filter")) !void {
        return self.linkEdge(flow, source, destination, false, false, null, filter, false);
    }

    // Physical selection is demanded by the destination. A call input is
    // actual->formal, and a call output is formal->actual. This describes only
    // topology demand: scalar facts and request modes still use substitution.
    fn linkCall(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId) !void {
        return self.linkEdge(flow, source, destination, false, false, null, .all, true);
    }

    fn linkEdge(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId, modes: bool, projected_modes: bool, blocked: ?Key, filter: @FieldType(Edge, "filter"), backward_demand: bool) !void {
        if (source == destination) return;
        // Never compare or coerce record representations structurally.
        const ty = ordinaryType(flow, self.typeOf(source));
        if (ty != ordinaryType(flow, self.typeOf(destination))) return;
        const descriptor = flow.out.pool.get(ty);
        const callable = descriptor == .callable;
        switch (descriptor) {
            .array, .struct_, .closure, .enum_, .callable => {},
            else => return,
        }
        if (callable and filter == .type_arguments) return;
        const edge: Edge = .{ .source = source, .destination = destination, .modes = modes and !callable, .projected_modes = projected_modes, .blocked = blocked, .backward_demand = backward_demand, .body = flow.shape_body, .filter = if (callable) .creator_result else filter };
        const seen = try self.edges.getOrPut(flow.gpa, edge);
        if (seen.found_existing) return;
        const index: EdgeId = @enumFromInt(seen.index);
        seen.value_ptr.* = .{};
        try self.appendIncident(flow.gpa, source, index);
        try self.appendIncident(flow.gpa, destination, index);
        if (edge.modes) try flow.graph().connect(self.rootFact(source), self.rootFact(destination));
        try self.scheduleChildren(flow, source);
        try self.scheduleChildren(flow, destination);
    }

    fn scheduleChildren(self: *RequestValues, flow: *RequestFlow, value: ValueId) !void {
        var id = self.childMap(value).iterator().next_child;
        while (id != .none) {
            try self.schedule(flow, id);
            id = self.projection_progress.items(.progress)[id.index()].next_child;
        }
    }

    fn schedule(self: *RequestValues, flow: *RequestFlow, id: ChildId) !void {
        const progress = &self.projection_progress.items(.progress)[id.index()];
        if (progress.queued) return;
        try self.pending.append(flow.gpa, id);
        if (@import("builtin").is_test) self.shape_work.projection_events += 1;
        progress.queued = true;
    }

    fn drain(self: *RequestValues, flow: *RequestFlow) !void {
        while (self.cursor < self.pending.items.len) {
            const row = self.pending.items[self.cursor].index();
            self.cursor += 1;
            const projection = self.projection_progress.items(.projection)[row];
            self.projection_progress.items(.progress)[row].queued = false;
            const child = self.projection_progress.items(.progress)[row].child;
            try self.seedChild(flow, @enumFromInt(row));
            const tail = self.incidentTail(projection.value);
            if (@import("builtin").is_test) self.shape_work.max_degree = @max(self.shape_work.max_degree, self.incidentCount(projection.value));
            const previous = self.projection_progress.items(.progress)[row].last_edge;
            var incident = if (previous == .none) self.incidentHead(projection.value) else self.nextIncident(previous, projection.value);
            // Reserve the captured prefix before projection can append more
            // endpoints. Those additions queue another turn; never follow a
            // changed tail through a reallocatable record pointer.
            self.projection_progress.items(.progress)[row].last_edge = tail;
            while (incident != .none) {
                const index = incident;
                incident = if (index == tail) .none else self.nextIncident(index, projection.value);
                if (@import("builtin").is_test) self.shape_work.incident_visits += 1;
                const edge = self.edges.keys()[index.index()];
                // Bound known request equations by their producing body.
                // Value/profile uncertainty is retained by its own evaluator;
                // this is not a runtime storage alias proof.
                if (flow.outsideRequestSources(edge.body)) continue;
                if (edge.blocked) |blocked| if (std.meta.eql(blocked, projection.key)) continue;
                switch (edge.filter) {
                    .all => {},
                    .type_arguments => if (projection.key != .type_argument) continue,
                    .creator_result => if (projection.key != .creator_result) continue,
                }
                const backward = edge.backward_demand and projection.key != .type_argument and projection.key != .creator_result;
                const forward = edge.source == projection.value;
                if (forward and backward) continue;
                const peer = if (forward) edge.destination else edge.source;
                const peer_id = try self.projectRow(flow, peer, projection.key);
                const other = self.projection_progress.items(.progress)[peer_id.index()];
                // Each endpoint's incident list is in edge insertion order.
                // The first endpoint to visit this edge creates the same
                // directed child link either way. Both endpoints still advance
                // their cursors, but only the first needs to probe the edge map.
                // A call with backward demand only propagates from its target.
                if (!backward and other.last_edge != .none and other.last_edge.index() >= index.index()) continue;
                if (forward) {
                    try self.link(flow, child, other.child, edge.projected_modes);
                } else if (backward) {
                    try self.linkCall(flow, other.child, child);
                } else {
                    try self.link(flow, other.child, child, edge.projected_modes);
                }
            }

            // Preserve FIFO order and discard processed work. Each copied
            // entry is paid for by an entry removed in the same compaction.
            const remaining = self.pending.items[self.cursor..];
            if (self.cursor >= remaining.len) {
                std.mem.copyForwards(ChildId, self.pending.items[0..remaining.len], remaining);
                self.pending.shrinkRetainingCapacity(remaining.len);
                self.cursor = 0;
            }
        }
    }
};

fn componentWalkAllocationFailure(gpa: std.mem.Allocator) !void {
    var values: RequestValues = .{};
    defer values.deinit(testing.allocator);
    for (0..3) |ordinal| try values.nodes.append(testing.allocator, .{ .ty = .unit, .fact = @enumFromInt(@as(u32, @intCast(ordinal))) });
    try values.putChild(testing.allocator, @enumFromInt(0), .{ .field = @enumFromInt(0) }, @enumFromInt(1));
    try values.putChild(testing.allocator, @enumFromInt(1), .{ .field = @enumFromInt(1) }, @enumFromInt(2));
    try values.putChild(testing.allocator, @enumFromInt(2), .{ .field = @enumFromInt(2) }, @enumFromInt(0));
    var walk = try RequestValues.Walk.init(gpa, &values, @enumFromInt(0));
    defer walk.deinit();
    var count: usize = 0;
    while (try walk.next()) |_| count += 1;
    try testing.expectEqual(@as(usize, 2), count);
}

fn typeUsePatternAllocationFailure(gpa: std.mem.Allocator) !void {
    var patterns: RequestPatterns = .{};
    defer patterns.deinit(gpa);
    const requested = try patterns.array(gpa, true, .ordinary);
    var arguments = [_]RequestPatterns.Id{ requested, .ordinary };
    const forward = try patterns.nominal(gpa, @enumFromInt(11), &arguments);
    arguments[0] = .ordinary;
    try std.testing.expectEqual(forward, try patterns.nominal(gpa, @enumFromInt(11), &.{ requested, .ordinary }));
    const reverse = try patterns.nominal(gpa, @enumFromInt(11), &.{ .ordinary, requested });
    try std.testing.expect(forward != reverse);
}

fn typeRequestPathAllocationFailure(gpa: std.mem.Allocator) !void {
    var path = [_]ComponentProjection{ .{ .field = @enumFromInt(0) }, .element };
    const source = [_]TypeRequest{.{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &path }};
    const copied = try copyTypeRequests(gpa, &source);
    defer freeTypeRequests(gpa, copied);
    path[0] = .element;
    try std.testing.expect(copied[0].path[0] == .field);
    try std.testing.expectEqual(@as(usize, 2), copied[0].path.len);
}

fn implementationOriginCacheOwnership(gpa: std.mem.Allocator) !void {
    var pool = try Typing.Builder.init(gpa);
    defer pool.deinit();
    const first = try pool.intern(.{ .parameter = .{ .name = "T", .owner = 3, .index = 0 } });
    const second = try pool.intern(.{ .parameter = .{ .name = "U", .owner = 4, .index = 0 } });
    const rows = [_]types_mod.Implementation{
        .{ .trait = types_mod.Implementation.no_trait, .head = .array, .ty = try pool.arrayOf(first, 3), .decl = .at(3), .parameters = 1 },
        .{ .trait = types_mod.Implementation.no_trait, .head = .array, .ty = try pool.arrayOf(second, 9), .decl = .at(4), .parameters = 1 },
    };
    var cache: ImplementationOriginCache = .{};
    defer cache.deinit(gpa);
    for (0..256) |_| {
        const origins = try cache.get(gpa, &pool, &rows, @enumFromInt(0));
        const origin = origins.origins[0].?;
        try std.testing.expect(origin.root == .receiver);
        try std.testing.expectEqual(@as(usize, 1), origins.path(origin).len);
        try std.testing.expect(origins.path(origin)[0] == .array);
    }
    _ = try cache.get(gpa, &pool, &rows, @enumFromInt(1));
    _ = try cache.get(gpa, &pool, &rows, @enumFromInt(0));
    try std.testing.expectEqual(@as(usize, 2), cache.builds);
}

fn associatedAdmissionOwnership(backing: std.mem.Allocator) !void {
    var counted = std.testing.FailingAllocator.init(backing, .{});
    const gpa = counted.allocator();
    var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
    defer out.deinit();
    out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
    const array = try out.pool.arrayOf(.f32, 4);
    var typing = out.pool.view();
    const states = [_]types_mod.BoundAdmission{.{ .owner = .{ .declaration = .at(1) }, .representative = .none, .trait = .at(2), .args = &.{ array, array }, .through_growing = false }};
    typing.bound_admissions = &states;
    // These helpers consume only the pool, retained admission rows and graph.
    // They neither parse source nor inspect any body/ownership representation.
    const unused_program: ExpandedProgram = undefined;
    const unused_resolution: Resolution = undefined;
    const unused_disposals: DisposalPlan = undefined;
    var sink = Sink.init(gpa);
    var flow: RequestFlow = .{ .gpa = gpa, .program = &unused_program, .resolution = &unused_resolution, .typing = &typing, .disposals = &unused_disposals, .sink = &sink, .out = &out };
    defer flow.deinit();
    const logical = try flow.type_uses.logical_scopes.intern(gpa, .{ .decl = .at(2), .args = &.{ array, array } });
    const first: RequestPatterns.Admission = .{ .context = @enumFromInt(0), .environment = .ordinary, .logical = logical, .receiver = .ordinary, .receiver_type = array, .state = @enumFromInt(0), .ordinal = 0 };
    var second = first;
    second.ordinal = 1;
    var other_context = first;
    other_context.context = @enumFromInt(1);
    const a = try flow.type_uses.admissionValue(&flow, first, array);
    const b = try flow.type_uses.admissionValue(&flow, second, array);
    const c = try flow.type_uses.admissionValue(&flow, other_context, array);
    try std.testing.expect(a != b and a != c);
    const environment = try flow.type_uses.admissionEnvironment(&flow, first, first.state);
    const patterns = &flow.type_uses.patterns;
    const pa = try patterns.admitted(gpa, first);
    const pb = try patterns.admitted(gpa, second);
    const joined = try patterns.joined(gpa, &.{ pa, pb });
    try std.testing.expect(joined != pa and joined != pb);
    const before = counted.alloc_index;
    const before_resize = counted.resize_index;
    for (0..256) |_| {
        try std.testing.expectEqual(a, try flow.type_uses.admissionValue(&flow, first, array));
        try std.testing.expectEqual(environment, try flow.type_uses.admissionEnvironment(&flow, second, first.state));
        try std.testing.expectEqual(joined, try patterns.joined(gpa, &.{ pa, pb }));
    }
    try std.testing.expectEqual(before, counted.alloc_index);
    try std.testing.expectEqual(before_resize, counted.resize_index);
    try std.testing.expectEqual(@as(usize, 3), flow.type_uses.pending_admissions.items.len);
    try std.testing.expectEqual(@as(usize, 1), flow.type_uses.admission_environments.count());
}

fn associatedLogicalScopeOwnership(backing: std.mem.Allocator) !void {
    var counted = std.testing.FailingAllocator.init(backing, .{});
    const gpa = counted.allocator();
    var scopes: RequestLogicalScopes = .{};
    defer scopes.deinit(gpa);
    var own = [_]TypeId{ .u8, .f32, .bool_ };
    var enclosing = [_]TypeId{ .u16, .f64 };
    const source: types_mod.Instantiation = .{ .decl = .at(1), .args = &own, .self_ty = .bool_, .impl = .at(2), .impl_args = &enclosing };
    const first = try scopes.intern(gpa, source);
    own[0] = .u32;
    enclosing[0] = .u64;
    try std.testing.expectEqual(TypeId.u8, scopes.get(first).args[0]);
    try std.testing.expectEqual(TypeId.u16, scopes.get(first).impl_args[0]);
    const key: types_mod.Instantiation = .{ .decl = .at(1), .args = &.{ .u8, .f32, .bool_ }, .self_ty = .bool_, .impl = .at(2), .impl_args = &.{ .u16, .f64 } };
    var swapped = key;
    swapped.args = &.{ .f32, .u8, .bool_ };
    try std.testing.expect(first != try scopes.intern(gpa, swapped));
    swapped = key;
    swapped.impl_args = &.{ .f64, .u16 };
    try std.testing.expect(first != try scopes.intern(gpa, swapped));
    swapped = key;
    swapped.self_ty = .u8;
    try std.testing.expect(first != try scopes.intern(gpa, swapped));
    swapped = key;
    swapped.impl = .at(3);
    try std.testing.expect(first != try scopes.intern(gpa, swapped));
    const before = counted.alloc_index;
    const before_resize = counted.resize_index;
    for (0..256) |_| try std.testing.expectEqual(first, try scopes.intern(gpa, key));
    try std.testing.expectEqual(before, counted.alloc_index);
    try std.testing.expectEqual(before_resize, counted.resize_index);
    var pool = try Typing.Builder.init(gpa);
    defer pool.deinit();
    const parameter = try pool.intern(.{ .parameter = .{ .name = "Outer", .owner = 2, .index = 0 } });
    const array = try pool.arrayOf(parameter, 3);
    const resolved = try scopes.get(first).through(&pool, array);
    try std.testing.expectEqual(TypeId.u16, pool.get(resolved).array.element);
    const self_parameter = try pool.intern(.{ .parameter = .{ .name = "Self", .owner = 1, .index = 2 } });
    try std.testing.expectEqual(TypeId.bool_, try scopes.get(first).through(&pool, self_parameter));
}

/// Source-owned request equations produced by the existing checked execution
/// consumer. Their identities never reuse legacy projected-child facts.
/// Borrowed targets and view-local requests remain independent.
const RequestViewGraph = struct {
    const Id = enum(u32) {
        _,
        fn index(self: @This()) usize {
            return @intFromEnum(self);
        }
    };
    const Origin = struct { site: @import("../ownership/cfg.zig").ValueFlow.ValueSite, set: @import("../ownership/cfg.zig").AliasRoutes.SetId };
    const ViewKind = enum { unknown, unsupported, ordinary, input, forward, product, selected, borrowed, range };
    // Request dependency is not value equality: negate(x), for example, may
    // inherit x's request while producing a different value. This recipe is
    // recorded by the existing expression consumer, never inferred from modes.
    const PhysicalRecipe = enum { transfer, observation, computation };
    const Node = struct {
        owner: InstanceId,
        ty: TypeId,
        kind: ViewKind = .unknown,
        numeric_operation: bool = false,
        physical: PhysicalRecipe = .transfer,
        physical_header: ?Id = null,
        physical_variant: ?types_mod.VariantOrdinal = null,
        parameter: u32 = 0,
        origin: ?Origin = null,
        parent: ?Id = null,
        projection: ComponentProjection = .element,
        sources: std.ArrayList(Id) = .empty,
        fields: std.AutoHashMapUnmanaged(ComponentProjection, Id) = .empty,
        seeds: std.ArrayList(RequestValues.Seed) = .empty,
    };
    const ProjectionKey = struct { parent: Id, step: ComponentProjection };
    sealed: bool = false,
    physical_sealed: bool = false,
    physical_source_count: usize = 0,
    by_fact: std.AutoHashMapUnmanaged(RepresentationFacts.FactId, Id) = .empty,
    nodes: std.MultiArrayList(Node) = .empty,
    projections: std.AutoHashMapUnmanaged(ProjectionKey, Id) = .empty,

    fn deinit(self: *@This(), gpa: std.mem.Allocator) void {
        for (self.nodes.items(.sources)) |*sources| sources.deinit(gpa);
        for (self.nodes.items(.fields)) |*fields| fields.deinit(gpa);
        for (self.nodes.items(.seeds)) |*seeds| seeds.deinit(gpa);
        self.nodes.deinit(gpa);
        self.by_fact.deinit(gpa);
        self.projections.deinit(gpa);
    }

    /// Authored execution recipes finish with RequestBody. Later closure
    /// allocates only synthetic RequestValues roots, never authored views.
    fn freeze(self: *@This()) void {
        std.debug.assert(!self.sealed);
        if (!self.physical_sealed) self.freezePhysical();
        self.sealed = true;
    }

    /// Physical source recipes close before the memory certificate is read.
    /// Certified memory dependencies may then extend qualification only: old
    /// computation atoms retain their identity and their projection answers.
    fn freezePhysical(self: *@This()) void {
        std.debug.assert(!self.sealed and !self.physical_sealed);
        self.physical_sealed = true;
        self.physical_source_count = self.nodes.len;
    }

    fn assertSourceMutable(self: *const @This(), id: Id) void {
        std.debug.assert(!self.sealed);
        std.debug.assert(!self.physical_sealed or id.index() >= self.physical_source_count);
    }

    fn projected(self: *@This(), gpa: std.mem.Allocator, parent: Id, step: ComponentProjection, ty: TypeId) !Id {
        const key: ProjectionKey = .{ .parent = parent, .step = step };
        if (self.projections.get(key)) |known| {
            std.debug.assert(self.nodes.items(.ty)[known.index()] == ty);
            return known;
        }
        std.debug.assert(!self.sealed);
        const id: Id = @enumFromInt(std.math.cast(u32, self.nodes.len) orelse return error.OutOfMemory);
        try self.nodes.append(gpa, .{ .owner = self.nodes.items(.owner)[parent.index()], .ty = ty, .kind = .selected, .parent = parent, .projection = step });
        errdefer _ = self.nodes.pop();
        try self.projections.put(gpa, key, id);
        return id;
    }

    fn alternatives(self: *@This(), gpa: std.mem.Allocator, owner: InstanceId, ty: TypeId, choices: []const Id) !Id {
        std.debug.assert(choices.len != 0);
        if (choices.len == 1) return choices[0];
        var sources: std.ArrayList(Id) = .empty;
        errdefer sources.deinit(gpa);
        try sources.appendSlice(gpa, choices);
        std.debug.assert(!self.sealed);
        const id: Id = @enumFromInt(std.math.cast(u32, self.nodes.len) orelse return error.OutOfMemory);
        try self.nodes.append(gpa, .{ .owner = owner, .ty = ty, .kind = .forward, .sources = sources });
        return id;
    }

    // Authored values and explicit certified summary ports are registered here.
    // Legacy RequestValues.project synthetic children must never become view
    // identities: that graph already contains the unresolved ancestor alias.
    fn register(self: *@This(), gpa: std.mem.Allocator, fact: RepresentationFacts.FactId, owner: InstanceId, ty: TypeId) !Id {
        if (self.by_fact.get(fact)) |known| return known;
        std.debug.assert(!self.sealed);
        const id: Id = @enumFromInt(std.math.cast(u32, self.nodes.len) orelse return error.OutOfMemory);
        try self.nodes.append(gpa, .{ .owner = owner, .ty = ty });
        errdefer _ = self.nodes.pop();
        try self.by_fact.put(gpa, fact, id);
        return id;
    }

    fn unsupported(self: *@This(), fact: RepresentationFacts.FactId) void {
        const id = self.by_fact.get(fact) orelse return;
        std.debug.assert(self.nodes.items(.kind)[id.index()] == .unknown);
        self.assertSourceMutable(id);
        self.nodes.items(.kind)[id.index()] = .unsupported;
    }

    fn operation(self: *@This(), fact: RepresentationFacts.FactId) void {
        const id = self.by_fact.get(fact) orelse return;
        self.assertSourceMutable(id);
        self.nodes.items(.numeric_operation)[id.index()] = true;
    }

    fn physicalRecipe(self: *@This(), fact: RepresentationFacts.FactId, recipe: PhysicalRecipe) void {
        const id = self.by_fact.get(fact) orelse return;
        self.assertSourceMutable(id);
        self.nodes.items(.physical)[id.index()] = recipe;
    }

    // Certified slot operations write element bytes, not the Storage header.
    // This is deliberately separate from the fresh post-inout request value.
    fn physicalHeader(self: *@This(), destination: RepresentationFacts.FactId, source: RepresentationFacts.FactId) void {
        const to = self.by_fact.get(destination) orelse return;
        const from = self.by_fact.get(source) orelse return;
        self.assertSourceMutable(to);
        std.debug.assert(self.nodes.items(.owner)[to.index()] == self.nodes.items(.owner)[from.index()]);
        std.debug.assert(self.nodes.items(.physical_header)[to.index()] == null);
        self.nodes.items(.physical_header)[to.index()] = from;
    }

    fn physicalVariant(self: *@This(), fact: RepresentationFacts.FactId, variant: types_mod.VariantOrdinal) void {
        const id = self.by_fact.get(fact) orelse return;
        self.assertSourceMutable(id);
        self.nodes.items(.physical_variant)[id.index()] = variant;
    }

    fn ordinary(self: *@This(), fact: RepresentationFacts.FactId) void {
        const id = self.by_fact.get(fact) orelse return;
        std.debug.assert(self.nodes.items(.kind)[id.index()] == .unknown);
        self.assertSourceMutable(id);
        self.nodes.items(.kind)[id.index()] = .ordinary;
    }

    fn input(self: *@This(), fact: RepresentationFacts.FactId, parameter: u32) void {
        const id = self.by_fact.get(fact).?;
        std.debug.assert(self.nodes.items(.kind)[id.index()] == .unknown);
        self.assertSourceMutable(id);
        self.nodes.items(.kind)[id.index()] = .input;
        self.nodes.items(.parameter)[id.index()] = parameter;
    }

    fn forward(self: *@This(), gpa: std.mem.Allocator, source: RepresentationFacts.FactId, destination: RepresentationFacts.FactId) !void {
        const from = self.by_fact.get(source) orelse return;
        const to = self.by_fact.get(destination) orelse return;
        // Calls bind an environment separately. They cannot accidentally
        // acquire a caller by transporting an unbound callee template node.
        if (self.nodes.items(.owner)[from.index()] != self.nodes.items(.owner)[to.index()]) return;
        if (from == to) return;
        std.debug.assert(!self.sealed);
        if (self.physical_sealed and to.index() < self.physical_source_count)
            std.debug.assert(self.nodes.items(.physical)[to.index()] == .computation);
        const kind = self.nodes.items(.kind)[to.index()];
        if (kind == .unknown) self.nodes.items(.kind)[to.index()] = .forward;
        // A source-specific product/selector/borrow equation owns its transfer
        // semantics; no legacy synthetic-child edge is added to that equation.
        if (self.nodes.items(.kind)[to.index()] != .forward) return;
        try self.nodes.items(.sources)[to.index()].append(gpa, from);
    }

    fn rangeRequest(self: *@This(), source: RepresentationFacts.FactId, destination: RepresentationFacts.FactId) void {
        const from = self.by_fact.get(source) orelse return;
        const to = self.by_fact.get(destination) orelse return;
        const kind = self.nodes.items(.kind)[to.index()];
        std.debug.assert(kind == .unknown or kind == .forward);
        self.assertSourceMutable(to);
        // A new descriptor inherits traversal intent. Its header fields do
        // not project through the owner's type.
        self.nodes.items(.kind)[to.index()] = .range;
        self.nodes.items(.parent)[to.index()] = from;
    }

    fn select(self: *@This(), destination: RepresentationFacts.FactId, parent: RepresentationFacts.FactId, step: ComponentProjection) void {
        const to = self.by_fact.get(destination) orelse return;
        const from = self.by_fact.get(parent) orelse return;
        std.debug.assert(self.nodes.items(.kind)[to.index()] == .unknown);
        self.assertSourceMutable(to);
        self.nodes.items(.kind)[to.index()] = .selected;
        self.nodes.items(.parent)[to.index()] = from;
        self.nodes.items(.projection)[to.index()] = step;
    }

    fn borrowTarget(self: *@This(), gpa: std.mem.Allocator, destination: RepresentationFacts.FactId, source_view: RepresentationFacts.FactId, checked_target: ?Id, origin: ?Origin) !void {
        const to = self.by_fact.get(destination) orelse return;
        const view = self.by_fact.get(source_view) orelse return;
        std.debug.assert(self.nodes.items(.kind)[to.index()] == .unknown);
        self.assertSourceMutable(to);
        self.nodes.items(.kind)[to.index()] = .borrowed;
        self.nodes.items(.origin)[to.index()] = origin;
        self.nodes.items(.parent)[to.index()] = checked_target;
        try self.nodes.items(.sources)[to.index()].append(gpa, view);
        // The target remains distinct from this view's own seeds/sources.
        // In particular, copy(view) must preserve view-local requests without
        // writing them back onto checked_target's storage definition.
    }

    fn product(self: *@This(), fact: RepresentationFacts.FactId) void {
        const id = self.by_fact.get(fact).?;
        std.debug.assert(self.nodes.items(.kind)[id.index()] == .unknown);
        self.assertSourceMutable(id);
        self.nodes.items(.kind)[id.index()] = .product;
        self.nodes.items(.physical)[id.index()] = .transfer;
    }

    fn field(self: *@This(), gpa: std.mem.Allocator, product_fact: RepresentationFacts.FactId, step: ComponentProjection, source: RepresentationFacts.FactId) !void {
        const parent = self.by_fact.get(product_fact) orelse return;
        const child = self.by_fact.get(source) orelse return;
        std.debug.assert(self.nodes.items(.kind)[parent.index()] == .product);
        // The caller supplies the existing checked ordinal/projection. No field
        // lookup, nominal matching, or type inference is performed here.
        self.assertSourceMutable(parent);
        try self.nodes.items(.fields)[parent.index()].put(gpa, step, child);
    }

    fn seed(self: *@This(), gpa: std.mem.Allocator, fact: RepresentationFacts.FactId, supplied: RequestValues.Seed) !void {
        const id = self.by_fact.get(fact) orelse return;
        if (supplied.pattern == .ordinary) return;
        for (self.nodes.items(.seeds)[id.index()].items) |known|
            if (std.meta.eql(known, supplied)) return;
        std.debug.assert(!self.sealed);
        try self.nodes.items(.seeds)[id.index()].append(gpa, supplied);
    }
};

/// Equality of closed source value transfers, for the kept-body protocol
/// witness only. An atom is a source value, never a storage identity or a mode.
/// The graph must be sealed before a question is asked. Every alternative must
/// resolve to the same atom; unsupported selectors and cycles remain unknown.
const RequestPhysicalValues = struct {
    const ViewId = RequestViewGraph.Id;
    const Query = struct { view: ViewId, field: ?types_mod.FieldOrdinal = null };
    const Answer = union(enum) { pending, unknown, atom: Query };
    const Plan = union(enum) { atom, unknown, one: Query, sources };
    const Frame = struct {
        query: Query,
        plan: Plan,
        cursor: usize = 0,
        candidate: ?Query = null,
        failed: bool = false,
    };
    gpa: std.mem.Allocator,
    graph: *const RequestViewGraph,
    memo: std.AutoHashMapUnmanaged(Query, Answer) = .empty,
    work: if (@import("builtin").is_test) struct { questions: usize = 0, edges: usize = 0 } else void = if (@import("builtin").is_test) .{} else {},

    fn deinit(self: *@This()) void {
        self.memo.deinit(self.gpa);
    }

    fn plan(self: *const @This(), query: Query) Plan {
        const view = self.graph.nodes.get(query.view.index());
        if (query.field != null) if (view.physical_header) |header|
            return .{ .one = .{ .view = header, .field = query.field } };
        if (view.physical == .computation) return .atom;
        if (view.physical == .observation and query.field == null) return .atom;
        switch (view.kind) {
            .ordinary => return if (query.field == null) .atom else .unknown,
            .input => return .atom,
            .unknown, .unsupported, .range => return .unknown,
            .forward => return if (view.sources.items.len == 0) .unknown else .sources,
            .product => {
                const field = query.field orelse return .atom;
                const child = view.fields.get(.{ .field = field }) orelse return .unknown;
                return .{ .one = .{ .view = child } };
            },
            .selected => {
                if (query.field != null or view.projection != .field) return .unknown;
                return .{ .one = .{ .view = view.parent.?, .field = view.projection.field } };
            },
            .borrowed => {
                if (query.field == null) return .atom;
                return .{ .one = .{ .view = view.parent orelse return .unknown, .field = query.field } };
            },
        }
    }

    fn dependency(self: *const @This(), frame: Frame) ?Query {
        return switch (frame.plan) {
            .atom, .unknown => null,
            .one => |one| if (frame.cursor == 0) one else null,
            .sources => blk: {
                const sources = self.graph.nodes.items(.sources)[frame.query.view.index()].items;
                if (frame.cursor == sources.len) break :blk null;
                break :blk .{ .view = sources[frame.cursor], .field = frame.query.field };
            },
        };
    }

    fn resolve(self: *@This(), query: Query) !?Query {
        std.debug.assert(self.graph.physical_sealed);
        if (self.memo.get(query)) |known| return switch (known) {
            .atom => |atom| atom,
            .unknown => null,
            .pending => unreachable,
        };
        var frames: std.ArrayList(Frame) = .empty;
        defer frames.deinit(self.gpa);
        // On allocation failure no partially explored answers are retained.
        // Previously completed answers remain valid on the immutable graph.
        errdefer {
            for (frames.items) |frame| _ = self.memo.remove(frame.query);
        }
        try frames.append(self.gpa, .{ .query = query, .plan = self.plan(query) });
        try self.memo.put(self.gpa, query, .pending);
        if (@import("builtin").is_test) self.work.questions += 1;
        while (frames.items.len != 0) {
            const top = frames.items.len - 1;
            if (self.dependency(frames.items[top])) |child| {
                const answer = self.memo.get(child) orelse {
                    try frames.append(self.gpa, .{ .query = child, .plan = self.plan(child) });
                    try self.memo.put(self.gpa, child, .pending);
                    if (@import("builtin").is_test) self.work.questions += 1;
                    continue;
                };
                if (@import("builtin").is_test) self.work.edges += 1;
                switch (answer) {
                    .pending, .unknown => frames.items[top].failed = true,
                    .atom => |atom| if (frames.items[top].candidate) |previous| {
                        if (!std.meta.eql(previous, atom)) frames.items[top].failed = true;
                    } else {
                        frames.items[top].candidate = atom;
                    },
                }
                frames.items[top].cursor += 1;
                continue;
            }
            const frame = frames.pop().?;
            self.memo.getPtr(frame.query).?.* = switch (frame.plan) {
                .atom => .{ .atom = frame.query },
                .unknown => .unknown,
                .one, .sources => if (!frame.failed and frame.candidate != null)
                    .{ .atom = frame.candidate.? }
                else
                    .unknown,
            };
        }
        return switch (self.memo.get(query).?) {
            .atom => |atom| atom,
            .unknown => null,
            .pending => unreachable,
        };
    }
};

/// A deliberately closed memory protocol, read from the checked execution and
/// selected calls. This does not infer aliases or an arbitrary heap state. A
/// successful certificate exports the actual stored/loaded value; role/type
/// metadata alone never supplies either answer.
const RequestKeptProtocols = struct {
    const FactId = RepresentationFacts.FactId;
    const Physical = RequestPhysicalValues.Query;
    const StorageField = RawAccesses.StorageField;
    const Call = struct { at: ExprId, normal: types_mod.NormalizedCall, result: FactId };
    const State = enum { pending, yes, no };
    const Frame = struct { owner: InstanceId, calls: std.ArrayList(Call), cursor: usize = 0, valid: bool };
    const VariantIndex = struct {
        eligible: bool = false,
        branches: std.AutoHashMapUnmanaged(types_mod.VariantOrdinal, bool) = .empty,
    };
    flow: *RequestFlow,
    values: RequestPhysicalValues,
    effects: std.AutoHashMapUnmanaged(InstanceId, State) = .empty,
    disposal_forwarding: std.AutoHashMapUnmanaged(InstanceId, ?InstanceId) = .empty,
    variant_indices: std.AutoHashMapUnmanaged(InstanceId, VariantIndex) = .empty,

    fn init(flow: *RequestFlow) @This() {
        return .{ .flow = flow, .values = .{ .gpa = flow.gpa, .graph = &flow.views } };
    }

    fn deinit(self: *@This()) void {
        self.values.deinit();
        self.effects.deinit(self.flow.gpa);
        self.disposal_forwarding.deinit(self.flow.gpa);
        var indices = self.variant_indices.valueIterator();
        while (indices.next()) |index| index.branches.deinit(self.flow.gpa);
        self.variant_indices.deinit(self.flow.gpa);
    }

    fn facts(self: *const @This(), owner: InstanceId) *RepresentationFacts.Facts {
        return self.flow.out.builder.representation_facts.get(owner).?;
    }

    fn fact(self: *const @This(), owner: InstanceId, expression: ExprId) ?FactId {
        return self.facts(owner).expressions.get(expression);
    }

    fn physical(self: *@This(), value: FactId, field: ?types_mod.FieldOrdinal) !?Physical {
        const view = self.flow.views.by_fact.get(value) orelse return null;
        return self.values.resolve(.{ .view = view, .field = field });
    }

    fn argument(self: *@This(), owner: InstanceId, call: Call, ordinal: usize) !?Physical {
        if (ordinal >= call.normal.args.len) return null;
        return self.physical(self.fact(owner, call.normal.args[ordinal]) orelse return null, null);
    }

    fn header(self: *@This(), owner: InstanceId, call: Call, field: StorageField) !?Physical {
        if (call.normal.args.len == 0) return null;
        return self.physical(self.fact(owner, call.normal.args[0]) orelse return null, field.ordinal());
    }

    fn zero(self: *const @This(), expression: ExprId) bool {
        const value = self.flow.typing.literalValue(self.flow.program.ast.withoutGroups(expression)) orelse return false;
        return value == .integer and value.integer == 0;
    }

    /// One acyclic execution path only. Tables are sized by this body's blocks
    /// and calls, and every retained event is visited once. Unsupported
    /// branches, placements, writes and call forms refuse this certificate.
    fn closedCalls(self: *@This(), owner: InstanceId, calls: *std.ArrayList(Call)) !bool {
        const flow = self.flow;
        const ast = &flow.program.ast;
        const key = flow.out.builder.instances.items[owner.index()].key;
        const source = sourceBody(ast, flow.resolution, flow.typing, key) orelse return false;
        if (source.body == .none or source.captures.len != 0) return false;
        const body_key: @import("../ownership/cfg.zig").ValueFlow.BodyKey = if (key.body == .closure)
            .{ .closure = flow.typing.closureOf(key.body.closure).expr }
        else
            .{ .declaration = source.decl };
        const execution = &flow.disposals.value_flow;
        const body = execution.bodyFor(body_key) orelse return false;
        const visited = try flow.gpa.alloc(bool, body.blocks.end - body.blocks.start);
        defer flow.gpa.free(visited);
        @memset(visited, false);
        var seen: std.AutoHashMapUnmanaged(ExprId, void) = .empty;
        defer seen.deinit(flow.gpa);
        var current = body.entry;
        while (true) {
            if (current.index() < body.blocks.start or current.index() >= body.blocks.end) return false;
            const local = current.index() - body.blocks.start;
            if (visited[local]) return false;
            visited[local] = true;
            const block = execution.blocks[current.index()];
            const operations = execution.operations.slice();
            for (block.operations.start..block.operations.end) |ordinal| {
                if (operations.items(.placement)[ordinal] != null) return false;
                if (!operations.items(.replaces)[ordinal]) continue;
                const pending = operations.items(.pending_for)[ordinal];
                if (pending == .none) return false;
                const accepted = flow.typing.call_index.callOf(flow.typing, pending) orelse return false;
                if (accepted.target != .declared or
                    (accepted.target.declared != flow.typing.raw_accesses.put and accepted.target.declared != flow.typing.raw_accesses.take)) return false;
            }
            for (execution.values[block.values.start..block.values.end]) |event| {
                if (event.placement != null) return false;
                if (event.expression == .none) return false;
                switch (ast.exprTag(event.expression)) {
                    .assign, .add_assign, .sub_assign, .mul_assign, .div_assign, .rem_assign => return false,
                    .call => {},
                    else => continue,
                }
                const normal = flow.typing.call_index.callOf(flow.typing, event.expression) orelse {
                    if (types_mod.variantOrdinalOf(&flow.resolution.variant_ordinals, &flow.typing.variant_uses, ast.withoutGroups(ast.call(event.expression).callee)) != null) continue;
                    return false;
                };
                if (normal.target != .declared) return false;
                const entry = try seen.getOrPut(flow.gpa, event.expression);
                if (entry.found_existing) return false;
                try calls.append(flow.gpa, .{ .at = event.expression, .normal = normal, .result = self.fact(owner, event.expression) orelse return false });
            }
            const successors = execution.edges[block.edges.start..block.edges.end];
            if (successors.len == 0) return true;
            if (successors.len != 1) return false;
            current = successors[0];
        }
    }

    fn primitiveRead(self: *const @This(), declaration: DeclId) bool {
        const raw = self.flow.typing.raw_accesses;
        return declaration == raw.stride or declaration == raw.owned_address_in or declaration == raw.address_raw;
    }

    fn pushEffect(self: *@This(), frames: *std.ArrayList(Frame), owner: InstanceId) !void {
        var calls: std.ArrayList(Call) = .empty;
        errdefer calls.deinit(self.flow.gpa);
        const key = self.flow.out.builder.instances.items[owner.index()].key;
        const source = sourceBody(&self.flow.program.ast, self.flow.resolution, self.flow.typing, key);
        var valid = source != null and source.?.body != .none and source.?.captures.len == 0;
        if (valid) {
            const signature = self.flow.typing.get(source.?.signature).callable;
            for (self.flow.typing.callableParams(signature)) |parameter|
                if (parameter.convention == .inout) {
                    valid = false;
                    break;
                };
        }
        if (valid) valid = try self.closedCalls(owner, &calls);
        try self.effects.put(self.flow.gpa, owner, .pending);
        errdefer _ = self.effects.remove(owner);
        try frames.append(self.flow.gpa, .{ .owner = owner, .calls = calls, .valid = valid });
    }

    /// Read-only helpers are certified through their selected source bodies.
    /// Recursive/unknown/external effects remain unsupported. Registering a
    /// state before its successors makes this finite in actual bodies+edges.
    fn pure(self: *@This(), owner: InstanceId) !bool {
        if (self.effects.get(owner)) |known| return known == .yes;
        var frames: std.ArrayList(Frame) = .empty;
        defer {
            for (frames.items) |*frame| frame.calls.deinit(self.flow.gpa);
            frames.deinit(self.flow.gpa);
        }
        errdefer {
            for (frames.items) |frame| _ = self.effects.remove(frame.owner);
        }
        try self.pushEffect(&frames, owner);
        while (frames.items.len != 0) {
            const top = frames.items.len - 1;
            if (frames.items[top].valid and frames.items[top].cursor < frames.items[top].calls.items.len) {
                const call = frames.items[top].calls.items[frames.items[top].cursor];
                const target = call.normal.target.declared;
                if (self.primitiveRead(target)) {
                    frames.items[top].cursor += 1;
                    continue;
                }
                const child = self.facts(frames.items[top].owner).calls.get(call.at) orelse {
                    frames.items[top].valid = false;
                    continue;
                };
                if (self.effects.get(child)) |known| {
                    if (known != .yes) frames.items[top].valid = false;
                    frames.items[top].cursor += 1;
                } else try self.pushEffect(&frames, child);
                continue;
            }
            var frame = frames.pop().?;
            self.effects.getPtr(frame.owner).?.* = if (frame.valid) .yes else .no;
            frame.calls.deinit(self.flow.gpa);
        }
        return self.effects.get(owner).? == .yes;
    }

    fn empty(self: *const @This(), expression: ExprId) bool {
        const ast = &self.flow.program.ast;
        var at = expression;
        while (at != .none) {
            at = ast.withoutGroups(at);
            if (ast.exprTag(at) == .unit_literal) return true;
            if (ast.exprTag(at) != .block) return false;
            const block = ast.blockOf(at);
            if (ast.blockStmts(block).len != 0) return false;
            at = block.tail;
        }
        return true;
    }

    fn buildVariantIndex(self: *@This(), owner: InstanceId) !VariantIndex {
        const flow = self.flow;
        const ast = &flow.program.ast;
        const key = flow.out.builder.instances.items[owner.index()].key;
        const source = sourceBody(ast, flow.resolution, flow.typing, key) orelse return .{};
        if (source.params.len != 1 or source.captures.len != 0) return .{};
        var at = source.body;
        while (at != .none) {
            at = ast.withoutGroups(at);
            if (ast.exprTag(at) != .block) break;
            const block = ast.blockOf(at);
            if (ast.blockStmts(block).len != 0) return .{};
            at = block.tail;
        }
        if (at == .none or (ast.exprTag(at) != .match_ and ast.exprTag(at) != .match_read)) return .{};
        const matched = ast.call(at);
        const parameters = self.facts(owner).parameters.items;
        if (parameters.len != 1) return .{};
        const actual = try self.physical(self.fact(owner, matched.callee) orelse return .{}, null) orelse return .{};
        const formal = try self.physical(parameters[0], null) orelse return .{};
        if (!std.meta.eql(actual, formal)) return .{};
        const ty = flow.views.nodes.items(.ty)[formal.view.index()];
        if (flow.out.pool.get(ty) != .enum_) return .{};
        var index: VariantIndex = .{ .eligible = true };
        errdefer index.branches.deinit(flow.gpa);
        var ordinal: usize = 0;
        while (ordinal + 1 < matched.args.len) : (ordinal += 2) {
            const accepted = types_mod.variantOrdinalOf(&flow.resolution.variant_ordinals, &flow.typing.variant_uses, matched.args[ordinal]) orelse {
                index.eligible = false;
                return index;
            };
            const entry = try index.branches.getOrPut(flow.gpa, @enumFromInt(accepted));
            if (entry.found_existing) {
                index.eligible = false;
                return index;
            }
            entry.value_ptr.* = flow.out.pool.view().variantFieldCount(ty, accepted) == 0 and self.empty(matched.args[ordinal + 1]);
        }
        return index;
    }

    fn emptyVariant(self: *@This(), owner: InstanceId, variant: types_mod.VariantOrdinal) !bool {
        if (self.variant_indices.get(owner)) |index|
            return index.eligible and (index.branches.get(variant) orelse false);
        var index = try self.buildVariantIndex(owner);
        errdefer index.branches.deinit(self.flow.gpa);
        try self.variant_indices.put(self.flow.gpa, owner, index);
        return index.eligible and (index.branches.get(variant) orelse false);
    }

    fn computeDisposalTarget(self: *@This(), selected: InstanceId) !?InstanceId {
        const key = self.flow.out.builder.instances.items[selected.index()].key;
        if (key.body != .declaration or key.body.declaration != self.flow.typing.raw_accesses.storage_dispose) return null;
        const inputs = self.facts(selected).parameters.items;
        if (inputs.len != 1) return null;
        var calls: std.ArrayList(Call) = .empty;
        defer calls.deinit(self.flow.gpa);
        if (!try self.closedCalls(selected, &calls) or calls.items.len != 1) return null;
        const release = calls.items[0];
        if (release.normal.args.len != 1) return null;
        const actual = try self.argument(selected, release, 0) orelse return null;
        const expected = try self.physical(inputs[0], StorageField.buffer.ordinal()) orelse return null;
        if (!std.meta.eql(actual, expected)) return null;
        return self.facts(selected).calls.get(release.at);
    }

    fn emptyDisposal(self: *@This(), owner: InstanceId, call: Call) !bool {
        if (call.normal.target.declared != self.flow.typing.raw_accesses.storage_dispose or call.normal.args.len != 1) return false;
        const buffer = try self.header(owner, call, .buffer) orelse return false;
        if (buffer.field != null) return false;
        const variant = self.flow.views.nodes.items(.physical_variant)[buffer.view.index()] orelse return false;
        const selected = self.facts(owner).calls.get(call.at) orelse return false;
        const target = if (self.disposal_forwarding.get(selected)) |known| known else answer: {
            const found = try self.computeDisposalTarget(selected);
            try self.disposal_forwarding.put(self.flow.gpa, selected, found);
            break :answer found;
        };
        return self.emptyVariant(target orelse return false, variant);
    }

    fn callProducing(self: *const @This(), by_result: *const std.AutoHashMapUnmanaged(RequestViewGraph.Id, usize), calls: []const Call, value: Physical) ?usize {
        if (value.field != null) return null;
        const ordinal = by_result.get(value.view) orelse return null;
        if (calls[ordinal].normal.target.declared != self.flow.typing.raw_accesses.owned_address_in or calls[ordinal].normal.args.len != 2) return null;
        return ordinal;
    }

    fn checked(self: *@This(), owner: InstanceId, keep: bool, calls: []const Call) !?FactId {
        const flow = self.flow;
        const raw = flow.typing.raw_accesses;
        const role = flow.typing.kept_body_contract orelse return null;
        var stores: std.ArrayList(usize) = .empty;
        defer stores.deinit(flow.gpa);
        var loads: std.ArrayList(usize) = .empty;
        defer loads.deinit(flow.gpa);
        var disposals: std.ArrayList(usize) = .empty;
        defer disposals.deinit(flow.gpa);
        var by_result: std.AutoHashMapUnmanaged(RequestViewGraph.Id, usize) = .empty;
        defer by_result.deinit(flow.gpa);
        for (calls, 0..) |call, ordinal| {
            if (flow.views.by_fact.get(call.result)) |view| {
                const entry = try by_result.getOrPut(flow.gpa, view);
                if (entry.found_existing) return null;
                entry.value_ptr.* = ordinal;
            }
            const declaration = call.normal.target.declared;
            if (declaration == raw.put or declaration == raw.take) {
                if (call.normal.args.len != (if (declaration == raw.put) @as(usize, 3) else 2) or !self.zero(call.normal.args[1])) return null;
                if (declaration == raw.put) try stores.append(flow.gpa, ordinal) else try loads.append(flow.gpa, ordinal);
            } else if (declaration == raw.storage_dispose) {
                if (!try self.emptyDisposal(owner, call)) return null;
                try disposals.append(flow.gpa, ordinal);
            } else if (!self.primitiveRead(declaration)) {
                if (!try self.pure(self.facts(owner).calls.get(call.at) orelse return null)) return null;
            }
        }
        if (!keep) {
            if (stores.items.len != 0 or loads.items.len != 1 or disposals.items.len != 1) return null;
            const loaded = calls[loads.items[0]];
            const inputs = self.facts(owner).parameters.items;
            if (inputs.len != 1 or disposals.items[0] <= loads.items[0]) return null;
            const at = try self.header(owner, loaded, .at) orelse return null;
            const incoming = try self.physical(inputs[0], null) orelse return null;
            const disposed = try self.header(owner, calls[disposals.items[0]], .at) orelse return null;
            if (!std.meta.eql(at, incoming) or !std.meta.eql(at, disposed)) return null;
            return loaded.result;
        }
        if (loads.items.len != 0 or stores.items.len != 2 or disposals.items.len != 2 or self.facts(owner).results.items.len != 1) return null;
        const returned = try self.physical(self.facts(owner).results.items[0], role.body_address) orelse return null;
        var body_store: ?usize = null;
        var buffer_store: ?usize = null;
        for (stores.items) |ordinal| {
            const address = try self.header(owner, calls[ordinal], .at) orelse return null;
            if (std.meta.eql(address, returned)) {
                if (body_store != null) return null;
                body_store = ordinal;
            } else buffer_store = ordinal;
        }
        const body = body_store orelse return null;
        const buffer = buffer_store orelse return null;
        if (buffer <= body) return null;
        const body_address = self.callProducing(&by_result, calls, returned) orelse return null;
        if (body_address >= body or !self.zero(calls[body_address].normal.args[1])) return null;
        const buffer_at = try self.header(owner, calls[buffer], .at) orelse return null;
        const buffer_address = self.callProducing(&by_result, calls, buffer_at) orelse return null;
        if (buffer_address >= body) return null;
        const first_buffer = try self.argument(owner, calls[body_address], 0) orelse return null;
        const second_buffer = try self.argument(owner, calls[buffer_address], 0) orelse return null;
        const saved_buffer = try self.argument(owner, calls[buffer], 2) orelse return null;
        if (!std.meta.eql(first_buffer, second_buffer) or !std.meta.eql(first_buffer, saved_buffer)) return null;
        const extent = try self.header(owner, calls[body], .len) orelse return null;
        const offset = try self.argument(owner, calls[buffer_address], 1) orelse return null;
        if (!std.meta.eql(extent, offset)) return null;
        // Successful checked body slot_put proves size(F) <= extent. The only
        // later byte store begins at that extent in the same buffer. This
        // proves disjoint ranges without assuming distinct pointer bits.
        for (stores.items) |stored| {
            const address = try self.header(owner, calls[stored], .at) orelse return null;
            var matching: usize = 0;
            for (disposals.items) |disposed| {
                if (disposed <= stored) continue;
                const released = try self.header(owner, calls[disposed], .at) orelse return null;
                if (std.meta.eql(address, released)) matching += 1;
            }
            if (matching != 1) return null;
        }
        return self.fact(owner, calls[body].normal.args[2]);
    }

    fn publish(self: *@This(), count: usize) !void {
        if (self.flow.typing.kept_body_contract == null) return;
        const raw = self.flow.typing.raw_accesses;
        for (0..count) |ordinal| {
            const owner: InstanceId = .at(@intCast(ordinal));
            const key = self.flow.out.builder.instances.items[ordinal].key;
            if (key.body != .declaration) continue;
            const declaration = key.body.declaration;
            if (declaration != raw.keep_body and declaration != raw.take_kept_body) continue;
            var calls: std.ArrayList(Call) = .empty;
            defer calls.deinit(self.flow.gpa);
            const result = if (try self.closedCalls(owner, &calls)) try self.checked(owner, declaration == raw.keep_body, calls.items) else null;
            if (result == null) {
                continue;
            }
            if (declaration == raw.keep_body) self.facts(owner).kept_body_store = result.? else self.facts(owner).kept_body_load = result.?;
        }
    }

    fn keptInput(self: *@This(), owner: InstanceId, ty: TypeId, address_parameter: ?u8) !RepresentationFacts.KeptBodyInput {
        const flow = self.flow;
        const row = self.facts(owner);
        if (row.kept_body_input) |known| {
            std.debug.assert(known.logical_type == ty);
            return known;
        }
        const fact_id = try flow.summaryValue(owner, ty);
        const parameter = std.math.cast(u32, row.parameters.items.len) orelse return error.OutOfMemory;
        try row.parameters.append(flow.gpa, fact_id);
        const input: RepresentationFacts.KeptBodyInput = .{ .fact = fact_id, .parameter = parameter, .logical_type = ty };
        row.kept_body_input = input;
        flow.views.input(fact_id, parameter);
        // Fixed written qualification remains a type-use question. Inferred
        // construction hints and runtime contents do not seed this channel.
        if (address_parameter) |ordinal| {
            const address_fact = row.parameters.items[ordinal];
            const address_view = flow.views.by_fact.get(address_fact).?;
            const address_ty = flow.values.typeOf(flow.values.by_fact.get(address_fact).?);
            const count = flow.views.nodes.items(.seeds)[address_view.index()].items.len;
            for (0..count) |index| {
                const seed = flow.views.nodes.items(.seeds)[address_view.index()].items[index];
                if (seed.kind != .written) continue;
                const pattern = try flow.type_uses.patterns.projected(flow.gpa, seed.pattern, address_ty, .{ .type_argument = 0 });
                try flow.values.seedAt(flow, flow.values.by_fact.get(fact_id).?, pattern, seed.context, .written);
            }
        } else {
            const key = flow.out.builder.instances.items[owner.index()].key;
            try flow.seedWritten(fact_id, flow.program.ast.declReturnRef(key.body.declaration), key.body.declaration, owner);
        }
        return input;
    }

    /// Pair the runtime's typed-byte receipt with an actual retained function
    /// creation and the exact witnessed Kept carrier. These are value ports;
    /// no raw Address scalar or shared F type acquires qualification.
    fn bindEntries(self: *@This()) !void {
        const flow = self.flow;
        const raw = flow.typing.raw_accesses;
        const role = flow.typing.kept_body_contract orelse return;
        const Entry = struct { address: u8, ty: TypeId, valid: bool = true };
        const Binding = struct { body: ?FactId, ambiguous: bool = false };
        var entries: std.AutoHashMapUnmanaged(InstanceId, Entry) = .empty;
        defer entries.deinit(flow.gpa);
        var creations: std.AutoHashMapUnmanaged(RequestViewGraph.Id, ?usize) = .empty;
        defer creations.deinit(flow.gpa);
        var keeps: std.AutoHashMapUnmanaged(RequestViewGraph.Id, usize) = .empty;
        defer keeps.deinit(flow.gpa);
        var bindings: std.AutoHashMapUnmanaged(usize, Binding) = .empty;
        defer bindings.deinit(flow.gpa);
        const call_count = flow.calls.items.len;
        for (0..call_count) |ordinal| {
            const call = flow.calls.items[ordinal];
            const key = flow.out.builder.instances.items[call.logical.index()].key;
            if (key.body != .declaration) continue;
            if (key.body.declaration == raw.keep_body and self.facts(call.logical).kept_body_store != null and call.result != null) {
                if (role.body_parameter >= call.arguments.len) continue;
                const ty = flow.values.typeOf(flow.values.by_fact.get(call.arguments[role.body_parameter]).?);
                const output = try flow.summaryValue(call.caller, ty);
                flow.views.physicalRecipe(output, .computation);
                flow.calls.items[ordinal].kept_output = output;
                try keeps.put(flow.gpa, flow.views.by_fact.get(call.result.?).?, ordinal);
            }
            if (key.body.declaration != raw.task_run_body) continue;
            const expression = call.sourceExpression() orelse continue;
            const value = flow.typing.call_index.functionValueOf(flow.typing, expression) orelse continue;
            if (value.target != .declared or value.target.declared != raw.task_run_body) continue;
            const row = self.facts(call.caller);
            const fact_id = if (call.placement) |placement|
                row.placed_expressions.get(.{ .expression = expression, .placement = placement })
            else
                row.expressions.get(expression);
            const created_value = try self.physical(fact_id orelse continue, null) orelse continue;
            if (created_value.field != null) continue;
            const entry = try creations.getOrPut(flow.gpa, created_value.view);
            if (entry.found_existing) entry.value_ptr.* = null else entry.value_ptr.* = ordinal;
        }
        for (flow.kept_receipts.items) |receipt| {
            const callback = try self.physical(receipt.callback, null) orelse continue;
            if (callback.field != null) continue;
            const creation = (creations.get(callback.view) orelse continue) orelse continue;
            const target = flow.calls.items[creation].logical;
            const parameters = self.facts(target).parameters.items;
            if (receipt.address_parameter >= parameters.len) continue;
            const address_ty = flow.values.typeOf(flow.values.by_fact.get(parameters[receipt.address_parameter]).?);
            const pool = flow.out.pool.view();
            const body_ty = raw.addressElement(&pool, address_ty) orelse continue;
            const entry = try entries.getOrPut(flow.gpa, target);
            if (entry.found_existing) {
                if (entry.value_ptr.address != receipt.address_parameter or entry.value_ptr.ty != body_ty) entry.value_ptr.valid = false;
            } else entry.value_ptr.* = .{ .address = receipt.address_parameter, .ty = body_ty };
            var body: ?FactId = null;
            if (try self.physical(receipt.address, null)) |address| {
                if (address.field == role.body_address) if (keeps.get(address.view)) |kept| {
                    const source = flow.calls.items[kept];
                    if (source.caller == receipt.caller) if (source.kept_output) |output| {
                        if (flow.values.typeOf(flow.values.by_fact.get(output).?) == body_ty) body = output;
                    };
                };
            }
            const binding = try bindings.getOrPut(flow.gpa, creation);
            if (binding.found_existing) {
                if (binding.value_ptr.body != body) binding.value_ptr.ambiguous = true;
            } else binding.value_ptr.* = .{ .body = body };
        }
        var entry_rows = entries.iterator();
        while (entry_rows.next()) |item| {
            if (item.value_ptr.valid) _ = try self.keptInput(item.key_ptr.*, item.value_ptr.ty, item.value_ptr.address);
        }
        // The recovery input decorates only the actual checked slot_take
        // result. Later local operations and returns keep their own equations.
        for (0..flow.out.builder.instances.items.len) |ordinal| {
            const owner: InstanceId = .at(@intCast(ordinal));
            if (self.facts(owner).kept_body_load) |loaded| {
                const ty = flow.values.typeOf(flow.values.by_fact.get(loaded).?);
                const input = try self.keptInput(owner, ty, null);
                try flow.transport(input.fact, loaded);
            }
        }
        for (0..call_count) |ordinal| {
            const call = flow.calls.items[ordinal];
            const input = self.facts(call.logical).kept_body_input orelse continue;
            std.debug.assert(call.arguments.len == input.parameter);
            var supplied: ?FactId = null;
            if (entries.get(call.logical)) |known| {
                if (known.valid) {
                    if (bindings.get(ordinal)) |binding| {
                        if (!binding.ambiguous) supplied = binding.body;
                    }
                }
            } else if (self.facts(call.caller).kept_body_input) |incoming| {
                if (entries.get(call.caller)) |known| {
                    if (known.valid and incoming.logical_type == input.logical_type and call.arguments.len != 0) {
                        const actual = try self.physical(call.arguments[0], null);
                        const expected = try self.physical(self.facts(call.caller).parameters.items[known.address], null);
                        if (actual != null and expected != null and std.meta.eql(actual.?, expected.?)) supplied = incoming.fact;
                    }
                }
            }
            const actual = supplied orelse unknown: {
                const value = try flow.summaryValue(call.caller, input.logical_type);
                flow.views.physicalRecipe(value, .computation);
                flow.views.unsupported(value);
                break :unknown value;
            };
            const arguments = try flow.gpa.alloc(FactId, call.arguments.len + 1);
            @memcpy(arguments[0..call.arguments.len], call.arguments);
            arguments[call.arguments.len] = actual;
            flow.gpa.free(call.arguments);
            flow.calls.items[ordinal].arguments = arguments;
            flow.calls.items[ordinal].kept_input = true;
            flow.calls.items[ordinal].kept_bound = supplied != null;
        }
        std.debug.assert(flow.calls.items.len == call_count);
    }
};

fn requestPhysicalValueOwnership(gpa: std.mem.Allocator) !void {
    var graph: RequestViewGraph = .{};
    defer graph.deinit(gpa);
    const FactId = RepresentationFacts.FactId;
    const owner: InstanceId = @enumFromInt(0);
    for (0..12) |index| _ = try graph.register(gpa, @enumFromInt(index), owner, .poison);
    graph.input(@enumFromInt(0), 0);
    graph.input(@enumFromInt(1), 1);
    try graph.forward(gpa, @enumFromInt(0), @enumFromInt(2));
    try graph.forward(gpa, @enumFromInt(0), @enumFromInt(3));
    graph.physicalRecipe(@enumFromInt(3), .computation);
    graph.product(@enumFromInt(4));
    try graph.field(gpa, @enumFromInt(4), .{ .field = @enumFromInt(0) }, @enumFromInt(2));
    try graph.field(gpa, @enumFromInt(4), .{ .field = @enumFromInt(1) }, @enumFromInt(1));
    graph.select(@enumFromInt(5), @enumFromInt(4), .{ .field = @enumFromInt(0) });
    try graph.forward(gpa, @enumFromInt(0), @enumFromInt(6));
    try graph.forward(gpa, @enumFromInt(1), @enumFromInt(6));
    try graph.forward(gpa, @enumFromInt(8), @enumFromInt(7));
    try graph.forward(gpa, @enumFromInt(7), @enumFromInt(8));
    try graph.forward(gpa, @enumFromInt(0), @enumFromInt(9));
    graph.physicalRecipe(@enumFromInt(9), .observation);
    try graph.borrowTarget(gpa, @enumFromInt(10), @as(FactId, @enumFromInt(0)), @enumFromInt(4), null);
    graph.physicalHeader(@enumFromInt(11), @enumFromInt(10));
    graph.freezePhysical();
    var values: RequestPhysicalValues = .{ .gpa = gpa, .graph = &graph };
    defer values.deinit();
    const Query = RequestPhysicalValues.Query;
    const computed: Query = .{ .view = @enumFromInt(3) };
    const computed_field: Query = .{ .view = @enumFromInt(3), .field = @enumFromInt(0) };
    try testing.expectEqual(computed, (try values.resolve(computed)).?);
    try testing.expectEqual(computed_field, (try values.resolve(computed_field)).?);
    // Force metadata append/growth and a new qualification dependency after
    // the physical question was memoized. Neither changes a source atom.
    for (12..40) |index| {
        _ = try graph.register(gpa, @enumFromInt(index), owner, .poison);
        graph.input(@enumFromInt(index), @intCast(index));
    }
    try graph.forward(gpa, @enumFromInt(12), @enumFromInt(3));
    graph.freeze();
    try testing.expectEqual(computed, (try values.resolve(computed)).?);
    try testing.expectEqual(computed_field, (try values.resolve(computed_field)).?);
    const input: Query = .{ .view = @enumFromInt(0) };
    try testing.expectEqual(input, (try values.resolve(.{ .view = @enumFromInt(2) })).?);
    try testing.expectEqual(input, (try values.resolve(.{ .view = @enumFromInt(5) })).?);
    try testing.expectEqual(Query{ .view = @enumFromInt(1) }, (try values.resolve(.{ .view = @enumFromInt(4), .field = @enumFromInt(1) })).?);
    try testing.expectEqual(input, (try values.resolve(.{ .view = @enumFromInt(10), .field = @enumFromInt(0) })).?);
    try testing.expectEqual(input, (try values.resolve(.{ .view = @enumFromInt(11), .field = @enumFromInt(0) })).?);
    try testing.expect(try values.resolve(.{ .view = @enumFromInt(11) }) == null);
    try testing.expectEqual(Query{ .view = @enumFromInt(3) }, (try values.resolve(.{ .view = @enumFromInt(3) })).?);
    try testing.expectEqual(Query{ .view = @enumFromInt(9) }, (try values.resolve(.{ .view = @enumFromInt(9) })).?);
    try testing.expect(try values.resolve(.{ .view = @enumFromInt(6) }) == null);
    try testing.expect(try values.resolve(.{ .view = @enumFromInt(7) }) == null);
    try testing.expect(try values.resolve(.{ .view = @enumFromInt(5), .field = @enumFromInt(0) }) == null);
}

// Initial bounded evaluator. Unsupported or cyclic source equations stay
// unknown; they do not become false and do not identify storage or contexts.
// It deliberately has no interprocedural substitution rule yet.
const RequestViewEvaluator = struct {
    const Work = if (@import("builtin").is_test) struct { queries: usize = 0, edges: usize = 0, seed_steps: usize = 0 } else void;
    const ViewId = RequestViewGraph.Id;
    const PathId = enum(u32) { root = 0, _ };
    const Path = struct { head: ComponentProjection, tail: PathId };
    const Query = struct { view: ViewId, path: PathId };
    // This key answers only the fixed annotation projection question. Storage
    // origins and inferred view dataflow remain keyed separately by Query.
    const SeedQuery = struct {
        pattern: RequestPatterns.Id,
        context: InstanceId,
        ty: TypeId,
        path: PathId,
        inherited: bool,
    };
    const Answer = enum { no, unknown, yes };
    const State = enum { pending, no, unknown, yes };
    const Frame = struct {
        query: Query,
        answer: Answer = .no,
        entered: bool = false,
        active: bool = false,
        first: usize = 0,
        cursor: usize = 0,
    };
    gpa: std.mem.Allocator,
    graph: *const RequestViewGraph,
    work: Work = if (@import("builtin").is_test) .{} else {},
    paths: std.ArrayList(Path) = .empty,
    path_index: std.AutoHashMapUnmanaged(Path, PathId) = .empty,
    // retainPortPath interns nonempty selectors for the lifetime of the
    // summaries. Within one evaluator, all calls using that selector can
    // reuse its linked path. Walk cursors are mutable and never keyed here.
    port_paths: std.AutoHashMapUnmanaged([*]const ComponentProjection, PathId) = .empty,
    results: std.AutoHashMapUnmanaged(Query, State) = .empty,
    active: std.AutoHashMapUnmanaged(ViewId, void) = .empty,
    seed_results: std.AutoHashMapUnmanaged(SeedQuery, Answer) = .empty,
    // The top frame owns the suffix beginning at first. Popping it restores
    // its parent's range. Keep only the peak live stack across queries.
    frames: std.ArrayList(Frame) = .empty,
    dependencies: std.ArrayList(Query) = .empty,
    seed_path: std.ArrayList(SeedQuery) = .empty,

    fn deinit(self: *@This()) void {
        self.paths.deinit(self.gpa);
        self.path_index.deinit(self.gpa);
        self.port_paths.deinit(self.gpa);
        self.results.deinit(self.gpa);
        self.active.deinit(self.gpa);
        self.seed_results.deinit(self.gpa);
        self.frames.deinit(self.gpa);
        self.dependencies.deinit(self.gpa);
        self.seed_path.deinit(self.gpa);
    }

    fn prepend(self: *@This(), head: ComponentProjection, tail: PathId) !PathId {
        const path: Path = .{ .head = head, .tail = tail };
        if (self.path_index.get(path)) |known| return known;
        const id: PathId = @enumFromInt(std.math.cast(u32, self.paths.items.len + 1) orelse return error.OutOfMemory);
        try self.paths.append(self.gpa, path);
        errdefer _ = self.paths.pop();
        try self.path_index.put(self.gpa, path, id);
        return id;
    }

    fn merge(answer: *Answer, source: ?bool) void {
        if (source) |known| {
            if (known) answer.* = .yes;
        } else if (answer.* != .yes) answer.* = .unknown;
    }

    fn finished(answer: Answer) State {
        return switch (answer) {
            .no => .no,
            .unknown => .unknown,
            .yes => .yes,
        };
    }

    fn value(answer: State) ?bool {
        return switch (answer) {
            .no => false,
            .yes => true,
            .pending, .unknown => null,
        };
    }

    // Context.seed reads the same normalized pattern projection routine as
    // RequestValues.seedChild; Context.input reads this sealed context's
    // ordered input requests. Neither callback performs semantic checking.
    fn mode(self: *@This(), fact: RepresentationFacts.FactId, context: anytype) !?bool {
        return self.componentMode(fact, &.{}, context);
    }

    fn componentMode(self: *@This(), fact: RepresentationFacts.FactId, selector: []const ComponentProjection, context: anytype) !?bool {
        const id = self.graph.by_fact.get(fact) orelse return null;
        return self.queryMode(id, try self.selectorPath(selector), context);
    }

    fn portMode(self: *@This(), fact: RepresentationFacts.FactId, selector: []const ComponentProjection, context: anytype) !?bool {
        std.debug.assert(selector.len != 0);
        const id = self.graph.by_fact.get(fact) orelse return null;
        const path = self.port_paths.get(selector.ptr) orelse compiled: {
            const compiled = try self.selectorPath(selector);
            try self.port_paths.put(self.gpa, selector.ptr, compiled);
            break :compiled compiled;
        };
        return self.queryMode(id, path, context);
    }

    fn selectorPath(self: *@This(), selector: []const ComponentProjection) !PathId {
        var selected_path: PathId = .root;
        var remaining = selector.len;
        while (remaining != 0) {
            remaining -= 1;
            selected_path = try self.prepend(selector[remaining], selected_path);
        }
        return selected_path;
    }

    fn queryMode(self: *@This(), id: ViewId, selected_path: PathId, context: anytype) !?bool {
        const node_view = self.graph.nodes.get(id.index());
        const typing = context.summaries.flow.out.pool.view();
        if (selected_path == .root and !carriesArray(&typing, node_view.ty) and !node_view.numeric_operation) return null;
        const root: Query = .{ .view = id, .path = selected_path };
        if (self.results.get(root)) |known| return value(known);
        const frames = &self.frames;
        const dependencies = &self.dependencies;
        std.debug.assert(frames.items.len == 0 and dependencies.items.len == 0);
        defer {
            frames.clearRetainingCapacity();
            dependencies.clearRetainingCapacity();
            self.active.clearRetainingCapacity();
        }
        try frames.append(self.gpa, .{ .query = root });
        while (frames.items.len != 0) {
            const top = frames.items.len - 1;
            const query = frames.items[top].query;
            if (!frames.items[top].entered) {
                frames.items[top].entered = true;
                if (@import("builtin").is_test) self.work.queries += 1;
                if (self.active.contains(query.view)) {
                    // This is an unsupported equation cycle, not a proof of
                    // ordinary mode or of equality with an ancestor's value.
                    try self.results.put(self.gpa, query, .unknown);
                    _ = frames.pop();
                    continue;
                }
                try self.active.put(self.gpa, query.view, {});
                frames.items[top].active = true;
                try self.results.put(self.gpa, query, .pending);
                const view = self.graph.nodes.get(query.view.index());
                for (view.seeds.items) |seed| merge(&frames.items[top].answer, try context.seed(view.ty, seed, self, query.path));
                if (frames.items[top].answer != .yes) switch (view.kind) {
                    .unknown, .unsupported => merge(&frames.items[top].answer, null),
                    .ordinary => if (query.path != .root) {
                        merge(&frames.items[top].answer, null);
                    },
                    .input => merge(&frames.items[top].answer, try context.input(view.owner, view.parameter, view.ty, self, query.path)),
                    .forward => for (view.sources.items) |source| {
                        try dependencies.append(self.gpa, .{ .view = source, .path = query.path });
                    },
                    .range => {
                        if (query.path == .root)
                            try dependencies.append(self.gpa, .{ .view = view.parent.?, .path = .root })
                        else if (view.sources.items.len == 0)
                            merge(&frames.items[top].answer, null);
                        for (view.sources.items) |source|
                            try dependencies.append(self.gpa, .{ .view = source, .path = query.path });
                    },
                    .selected => {
                        const path = try self.prepend(view.projection, query.path);
                        try dependencies.append(self.gpa, .{ .view = view.parent.?, .path = path });
                    },
                    .borrowed => {
                        if (view.parent) |target|
                            try dependencies.append(self.gpa, .{ .view = target, .path = query.path })
                        else
                            merge(&frames.items[top].answer, null);
                        for (view.sources.items) |source| try dependencies.append(self.gpa, .{ .view = source, .path = query.path });
                    },
                    .product => if (query.path != .root) {
                        const part = self.paths.items[@intFromEnum(query.path) - 1];
                        if (view.fields.get(part.head)) |child|
                            try dependencies.append(self.gpa, .{ .view = child, .path = part.tail })
                        else
                            merge(&frames.items[top].answer, null);
                    },
                };
            }
            if (frames.items[top].answer != .yes and frames.items[top].cursor < dependencies.items.len) {
                const child = dependencies.items[frames.items[top].cursor];
                if (@import("builtin").is_test) self.work.edges += 1;
                if (self.results.get(child)) |known| {
                    merge(&frames.items[top].answer, value(known));
                    frames.items[top].cursor += 1;
                } else {
                    const first = dependencies.items.len;
                    try frames.append(self.gpa, .{ .query = child, .first = first, .cursor = first });
                }
                continue;
            }
            const leaving = frames.pop().?;
            dependencies.shrinkRetainingCapacity(leaving.first);
            if (leaving.active) {
                const removed = self.active.remove(leaving.query.view);
                std.debug.assert(removed);
            }
            try self.results.put(self.gpa, leaving.query, finished(leaving.answer));
        }
        return value(self.results.get(root).?);
    }
};

/// Bounded source-view consumer. Aggregate inputs reached by source calls still
/// use the existing summary until parametric profile bindings are available;
/// they are unknown here, never an ordinary lower bound published as truth.
const RequestViewContext = struct {
    summaries: *RequestSummaries,

    // Compare one already checked port path with an interned selector without
    // flattening each suffix or scanning every input port for every query.
    fn pathOrder(evaluator: *const RequestViewEvaluator, left: []const ComponentProjection, right: RequestViewEvaluator.PathId) std.math.Order {
        var cursor = right;
        for (left) |step| {
            if (cursor == .root) return .gt;
            const part = evaluator.paths.items[@intFromEnum(cursor) - 1];
            if (!std.meta.eql(step, part.head)) return if (componentRequestLess({}, .{ .parameter = 0, .path = &.{step} }, .{ .parameter = 0, .path = &.{part.head} })) .lt else .gt;
            cursor = part.tail;
        }
        return if (cursor == .root) .eq else .lt;
    }

    fn input(self: @This(), owner: InstanceId, parameter: u32, ty: TypeId, evaluator: *RequestViewEvaluator, path: RequestViewEvaluator.PathId) !?bool {
        const flow = self.summaries.flow;
        const current = self.summaries.view_context;
        const logical = flow.logical_origins.get(current) orelse current;
        if (owner != logical) return null;
        const key = flow.out.builder.instances.items[current.index()].key;
        if (parameter < key.input_profiles.len) if (self.summaries.profile_builder) |profiles| {
            var selected = key.input_profiles[parameter];
            var suffix = path;
            while (selected != .none and suffix != .root) {
                const part = evaluator.paths.items[@intFromEnum(suffix) - 1];
                selected = try profiles.resolve(.{ .field = .{ .parent = selected, .step = part.head } });
                suffix = part.tail;
            }
            if (selected != .none) switch (profiles.mode(selected)) {
                .requested => return true,
                .ordinary => return false,
                .unknown => {},
            };
        };
        if (path == .root) {
            if (!carriesLaneStorage(flow, ty)) return false;
            return key.representations.len != 0 and key.representations[parameter];
        }
        // No runtime request tags cross an opaque entry. Its fixed written
        // requests are evaluated independently by seed(), including fields.
        if (self.summaries.view_incoming[logical.index()] == 0 and key.component_requests.len == 0) return false;
        const range = self.summaries.by_body[logical.index()];
        const ports = self.summaries.ports.items[range.start..range.end];
        var lo: usize = 0;
        var hi = ports.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const port = ports[mid];
            const before = port.input == .value and (port.input.value < parameter or (port.input.value == parameter and pathOrder(evaluator, port.path, path) == .lt));
            if (before) lo = mid + 1 else hi = mid;
        }
        // Absence is ordinary only inside the already closed canonical input
        // domain. A selector not asked by that summary remains unknown.
        if (lo == ports.len or ports[lo].input != .value or ports[lo].input.value != parameter or pathOrder(evaluator, ports[lo].path, path) != .eq) return null;
        lo = 0;
        hi = key.component_requests.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const request = key.component_requests[mid];
            if (request.parameter < parameter or (request.parameter == parameter and pathOrder(evaluator, request.path, path) == .lt)) lo = mid + 1 else hi = mid;
        }
        return lo < key.component_requests.len and key.component_requests[lo].parameter == parameter and pathOrder(evaluator, key.component_requests[lo].path, path) == .eq;
    }

    fn seed(self: @This(), source_ty: TypeId, supplied: RequestValues.Seed, evaluator: *RequestViewEvaluator, path: RequestViewEvaluator.PathId) !?bool {
        const flow = self.summaries.flow;
        var current = supplied.pattern;
        var ty = source_ty;
        var remaining = path;
        var inherited = false;
        const visited = &evaluator.seed_path;
        defer visited.clearRetainingCapacity();
        const answer: ?bool = result: while (true) {
            const query: RequestViewEvaluator.SeedQuery = .{
                .pattern = current,
                .context = supplied.context,
                .ty = ty,
                .path = remaining,
                .inherited = inherited,
            };
            if (evaluator.seed_results.get(query)) |known| break :result switch (known) {
                .no => false,
                .unknown => null,
                .yes => true,
            };
            try visited.append(evaluator.gpa, query);
            if (remaining == .root) {
                if (inherited) break :result true;
                if (current == .ordinary) break :result false;
                const patterns = &flow.type_uses.patterns;
                const index = @intFromEnum(current) - 1;
                break :result switch (patterns.nodes.items(.kind)[index]) {
                    .array, .nominal => patterns.nodes.items(.requested)[index],
                    .callable => false,
                    .parameter, .call_input, .creator_result, .projection, .admission, .joined => null,
                };
            }
            if (@import("builtin").is_test) evaluator.work.seed_steps += 1;
            if (current == .ordinary and !inherited) break :result false;
            const part = evaluator.paths.items[@intFromEnum(remaining) - 1];
            remaining = part.tail;
            const parent = RequestValues.ordinaryType(flow, ty);
            var request = inherited;
            if (current != .ordinary) {
                const index = @intFromEnum(current) - 1;
                const patterns = &flow.type_uses.patterns;
                switch (patterns.nodes.items(.kind)[index]) {
                    .parameter, .call_input, .creator_result, .projection, .admission, .joined => break :result null,
                    .array => request = request or patterns.nodes.items(.requested)[index],
                    .nominal => {},
                    .callable => break :result null,
                }
                current = try RequestValues.childPattern(flow, ty, .{ .pattern = current, .context = supplied.context, .kind = supplied.kind }, part.head) orelse break :result null;
            }
            // The normalizer above can intern substituted types. Reacquire
            // the pool view rather than keeping its borrowed slices across it.
            const view = flow.out.pool.view();
            ty = switch (part.head) {
                .field => |ordinal| switch (view.get(parent)) {
                    .struct_ => view.fieldType(parent, ordinal.index()),
                    else => break :result null,
                },
                .element => RequestValues.elementType(flow, parent) orelse break :result null,
                .type_argument => break :result null,
                .creator_result => requestCreatorResult(&view, parent) orelse break :result null,
                .payload => |payload| if (view.get(parent) == .enum_) view.variantFieldType(parent, @intFromEnum(payload.variant), payload.index) else break :result null,
            };
            inherited = request and componentReceivesRootRequest(&view, part.head, ty);
        };
        const state: RequestViewEvaluator.Answer = if (answer) |known| (if (known) .yes else .no) else .unknown;
        for (visited.items) |query| try evaluator.seed_results.put(evaluator.gpa, query, state);
        return answer;
    }
};

// Annotation overlays use the existing canonical support set, rather than
// copying every inherited seed along every value/call path.
const RequestProfileSeeds = struct {
    const Supports = RepresentationFacts.Supports;
    const SupportId = RepresentationFacts.SupportId;
    const OriginId = RepresentationFacts.OriginId;
    const Written = struct { supplied: RequestValues.Seed, owner: InstanceId };
    const Leaf = union(enum) { unknown, written: Written };
    const Projection = struct { ty: TypeId, step: ComponentProjection };
    const Transform = struct {
        memo: std.AutoHashMapUnmanaged(SupportId, SupportId) = .empty,
        visits: usize = 0,
    };
    gpa: std.mem.Allocator,
    flow: *RequestFlow,
    store: Supports,
    leaves: std.ArrayList(Leaf) = .empty,
    known: std.AutoHashMapUnmanaged(Leaf, OriginId) = .empty,
    projections: std.AutoHashMapUnmanaged(Projection, *Transform) = .empty,
    modes: std.AutoHashMapUnmanaged(TypeId, *Transform) = .empty,

    fn init(flow: *RequestFlow) @This() {
        return .{ .gpa = flow.gpa, .flow = flow, .store = Supports.init(flow.gpa) };
    }

    fn deinit(self: *@This()) void {
        var projections = self.projections.valueIterator();
        while (projections.next()) |entry| {
            entry.*.memo.deinit(self.gpa);
            self.gpa.destroy(entry.*);
        }
        self.projections.deinit(self.gpa);
        var modes = self.modes.valueIterator();
        while (modes.next()) |entry| {
            entry.*.memo.deinit(self.gpa);
            self.gpa.destroy(entry.*);
        }
        self.modes.deinit(self.gpa);
        self.leaves.deinit(self.gpa);
        self.known.deinit(self.gpa);
        self.store.deinit();
    }

    fn leaf(self: *@This(), value: Leaf) !SupportId {
        if (self.known.get(value)) |known| return self.store.input(known);
        const id = inserted: {
            const created: OriginId = @enumFromInt(std.math.cast(u32, self.leaves.items.len + 1) orelse return error.OutOfMemory);
            try self.leaves.append(self.gpa, value);
            errdefer _ = self.leaves.pop();
            try self.known.put(self.gpa, value, created);
            break :inserted created;
        };
        // The leaf has transferred to the interner. Later failures leave it
        // owned there; no error defer removes a published entry.
        return self.store.input(id);
    }

    fn written(self: *@This(), seeds: []const RequestValues.Seed, owner: InstanceId) !SupportId {
        var root: SupportId = .empty;
        for (seeds) |seed| root = try self.store.join(root, try self.leaf(.{ .written = .{ .supplied = seed, .owner = owner } }));
        return root;
    }

    fn transform(self: *@This(), comptime Key: type, index: *std.AutoHashMapUnmanaged(Key, *Transform), key: Key) !*Transform {
        if (index.get(key)) |known| return known;
        const result = inserted: {
            const created = try self.gpa.create(Transform);
            errdefer self.gpa.destroy(created);
            created.* = .{};
            try index.put(self.gpa, key, created);
            break :inserted created;
        };
        return result;
    }

    fn projected(self: *@This(), root: SupportId, ty: TypeId, step: ComponentProjection) !SupportId {
        const cached = try self.transform(Projection, &self.projections, .{ .ty = ty, .step = step });
        const Context = struct {
            seeds: *RequestProfileSeeds,
            ty: TypeId,
            step: ComponentProjection,

            pub fn resolve(context: @This(), origin: OriginId) std.mem.Allocator.Error!SupportId {
                const seeds = context.seeds;
                const parent = RequestValues.ordinaryType(seeds.flow, context.ty);
                const child = childType(seeds.flow, parent, context.step) orelse return seeds.leaf(.unknown);
                if (origin == .constant) {
                    const typing = seeds.flow.out.pool.view();
                    return if (componentReceivesRootRequest(&typing, context.step, child)) seeds.store.input(.constant) else .empty;
                }
                const source = seeds.leaves.items[@intFromEnum(origin) - 1];
                if (source == .unknown) return seeds.leaf(.unknown);
                const supplied = source.written.supplied;
                const pattern = try RequestValues.childPattern(seeds.flow, context.ty, supplied, context.step) orelse return seeds.leaf(.unknown);
                var result = if (pattern == .ordinary) SupportId.empty else try seeds.leaf(.{ .written = .{ .supplied = .{ .pattern = pattern, .context = supplied.context, .kind = supplied.kind }, .owner = source.written.owner } });
                const patterns = &seeds.flow.type_uses.patterns;
                if (supplied.pattern != .ordinary) {
                    const ordinal = @intFromEnum(supplied.pattern) - 1;
                    if (patterns.nodes.items(.kind)[ordinal] == .array and patterns.nodes.items(.requested)[ordinal]) {
                        const typing = seeds.flow.out.pool.view();
                        if (componentReceivesRootRequest(&typing, context.step, child)) result = try seeds.store.join(result, try seeds.store.input(.constant));
                    }
                }
                return result;
            }
        };
        return self.store.map(root, self.gpa, &cached.memo, Context{ .seeds = self, .ty = ty, .step = step }, &cached.visits);
    }

    fn childType(flow: *RequestFlow, ty: TypeId, step: ComponentProjection) ?TypeId {
        const parent = RequestValues.ordinaryType(flow, ty);
        const typing = flow.out.pool.view();
        return switch (step) {
            .field => |ordinal| if (typing.get(parent) == .struct_) typing.fieldType(parent, ordinal.index()) else null,
            .element => RequestValues.elementType(flow, parent),
            .type_argument => |ordinal| requestTypeArgument(&typing, parent, ordinal),
            .creator_result => requestCreatorResult(&typing, parent),
            .payload => |part| if (typing.get(parent) == .enum_) typing.variantFieldType(parent, @intFromEnum(part.variant), part.index) else null,
        };
    }

    fn mode(self: *@This(), root: SupportId, ty: TypeId) !RequestProfiles.Mode {
        const cached = try self.transform(TypeId, &self.modes, ty);
        const Context = struct {
            seeds: *RequestProfileSeeds,
            pub fn resolve(context: @This(), origin: OriginId) std.mem.Allocator.Error!SupportId {
                const seeds = context.seeds;
                if (origin == .constant) return seeds.store.input(.constant);
                const source = seeds.leaves.items[@intFromEnum(origin) - 1];
                if (source == .unknown) return seeds.leaf(.unknown);
                const pattern = source.written.supplied.pattern;
                if (pattern == .ordinary) return .empty;
                const patterns = &seeds.flow.type_uses.patterns;
                const ordinal = @intFromEnum(pattern) - 1;
                return switch (patterns.nodes.items(.kind)[ordinal]) {
                    .array, .nominal => if (patterns.nodes.items(.requested)[ordinal]) seeds.store.input(.constant) else .empty,
                    .callable => .empty,
                    .parameter => selected: {
                        const parameter = patterns.nodes.items(.parameter_key)[ordinal];
                        const owner = source.written.owner;
                        const logical = seeds.flow.logical_origins.get(owner) orelse owner;
                        if (source.written.supplied.context != logical) break :selected seeds.leaf(.unknown);
                        const facts = seeds.flow.out.builder.representation_facts.get(logical) orelse break :selected seeds.leaf(.unknown);
                        // Only an already demanded numeric root has a closed negative domain.
                        if (!facts.type_parameters.contains(parameter)) break :selected seeds.leaf(.unknown);
                        const requested = seeds.flow.out.builder.instances.items[owner.index()].key.type_requests;
                        const needle: TypeRequest = .{ .parameter = parameter, .path = &.{} };
                        var lo: usize = 0;
                        var hi = requested.len;
                        while (lo < hi) {
                            const mid = lo + (hi - lo) / 2;
                            if (typeRequestLess({}, requested[mid], needle)) lo = mid + 1 else hi = mid;
                        }
                        if (lo < requested.len and std.meta.eql(requested[lo].parameter, parameter) and requested[lo].path.len == 0) break :selected seeds.store.input(.constant);
                        if (source.written.supplied.kind == .construction and parameter.kind == .written) {
                            var hint = parameter;
                            hint.kind = .construction;
                            if (!facts.type_parameters.contains(hint)) break :selected seeds.leaf(.unknown);
                            const hinted: TypeRequest = .{ .parameter = hint, .path = &.{} };
                            lo = 0;
                            hi = requested.len;
                            while (lo < hi) {
                                const mid = lo + (hi - lo) / 2;
                                if (typeRequestLess({}, requested[mid], hinted)) lo = mid + 1 else hi = mid;
                            }
                            if (lo < requested.len and std.meta.eql(requested[lo].parameter, hint) and requested[lo].path.len == 0) break :selected seeds.store.input(.constant);
                        }
                        break :selected .empty;
                    },
                    .call_input, .creator_result, .projection, .admission, .joined => seeds.leaf(.unknown),
                };
            }
        };
        const mapped = try self.store.map(root, self.gpa, &cached.memo, Context{ .seeds = self }, &cached.visits);
        if (self.store.contains(mapped, .constant)) return .requested;
        return if (mapped == .empty) .ordinary else .unknown;
    }
};

/// Prototype of closed input profiles. Source/origin interpretation stays in
/// this producer; only logical shape, answers and demanded transitions survive.
const RequestProfileBuilder = struct {
    const FactId = RepresentationFacts.FactId;
    const Id = RequestProfileId;
    const Mode = RequestProfiles.Mode;
    const Seeds = RequestProfileSeeds;
    const SupportId = RepresentationFacts.SupportId;
    const OriginId = RepresentationFacts.OriginId;
    const EnvironmentId = enum(u32) { none = 0, _ };
    const FamilyId = enum(u32) { _ };
    const Birth = struct { caller: InstanceId, call: usize };
    const TypeContextId = enum(u32) { _ };
    const TypeContext = struct { logical: InstanceId, requests: []const TypeRequest };
    const TypeContextHash = struct {
        pub fn hash(_: @This(), value: TypeContext) u64 {
            var h: std.hash.Wyhash = .init(0);
            std.hash.autoHash(&h, value.logical);
            hashTypeRequests(&h, value.requests);
            return h.final();
        }
        pub fn eql(_: @This(), a: TypeContext, b: TypeContext) bool {
            return a.logical == b.logical and typeRequestsEqual(a.requests, b.requests);
        }
    };
    const Frames = RepresentationFacts.VersionMap(TypeContextId, InstanceId);
    const Trace = struct { root: Frames.Root = .empty, depth: usize = 0 };
    const EnvironmentKey = struct { family: FamilyId, owner: InstanceId };
    const Derived = struct { family: FamilyId, birth: Birth };
    const CallBinding = struct { caller: InstanceId, environment: EnvironmentId, call: usize };
    const Environment = struct { owner: InstanceId, inputs: []Id = &.{}, derived: ?Derived = null, call: ?CallBinding = null, loops: SupportId = .empty };
    const MatchKey = struct { logical: InstanceId, type_context: TypeContextId, site: ExprId, placement: ?@import("../ownership/cfg.zig").Placement };
    const Match = struct { memo: std.AutoHashMapUnmanaged(SupportId, SupportId) = .empty, visits: usize = 0 };
    const Registry = struct { root: SupportId, parameter: u32, ty: TypeId };
    const Family = struct { site: ExprId, placement: ?@import("../ownership/cfg.zig").Placement, logical: InstanceId, type_context: TypeContextId, variables: []Id, templates: []Id, arguments: []const FactId, environment: EnvironmentId, anchor: InstanceId };
    const Recurrence = struct { family: FamilyId, parameter: u32 };
    const Source = struct { view: RequestViewGraph.Id, owner: InstanceId, environment: EnvironmentId = .none };
    const Field = struct { parent: Id, step: ComponentProjection };
    const Alternatives = struct { root: SupportId, step: ComponentProjection, parent_type: TypeId };
    const Query = union(enum) { source: Source, field: Field, alternatives: Alternatives, registry: Registry };
    const Opaque = struct { boundary: RequestViewGraph.Id, owner: InstanceId, ty: TypeId, seeds: SupportId, base: Mode };
    const Overlay = struct { parent: Id, ty: TypeId, seeds: SupportId };
    const Leaf = struct { ty: TypeId, mode: Mode };
    const Recipe = union(enum) { leaf, unavailable, product: Source, boundary: Opaque, overlay: Overlay, alternatives: SupportId, recurrence: Recurrence };
    const ChoiceKey = struct { ty: TypeId, root: SupportId };
    const DecorationKey = struct { ty: TypeId, seeds: SupportId };
    const Decoration = struct { memo: std.AutoHashMapUnmanaged(SupportId, SupportId) = .empty, visits: usize = 0 };
    const Meta = struct { recipe: Recipe, seeds: SupportId = .empty, ancestry: SupportId = .empty, loops: SupportId = .empty };
    const Frame = struct {
        query: Query,
        entered: bool = false,
        active: bool = false,
        project_after: bool = false,
        direct: ?Id = null,
        dependencies: std.ArrayList(Query) = .empty,
        answers: std.ArrayList(Id) = .empty,
        cursor: usize = 0,
    };
    gpa: std.mem.Allocator,
    summaries: *RequestSummaries,
    seeds: Seeds,
    provenance: RepresentationFacts.Supports,
    loop_origins: RepresentationFacts.Supports,
    context_loops: std.AutoHashMapUnmanaged(InstanceId, SupportId) = .empty,
    births: std.AutoHashMapUnmanaged(InstanceId, Birth) = .empty,
    traces: std.AutoHashMapUnmanaged(InstanceId, Trace) = .empty,
    frames: Frames,
    type_contexts: std.HashMapUnmanaged(TypeContext, TypeContextId, TypeContextHash, std.hash_map.default_max_load_percentage) = .empty,
    annotation_owners: std.AutoHashMapUnmanaged(TypeContextId, InstanceId) = .empty,
    family_environments: std.AutoHashMapUnmanaged(EnvironmentKey, EnvironmentId) = .empty,
    call_environments: std.AutoHashMapUnmanaged(CallBinding, EnvironmentId) = .empty,
    result_calls: std.AutoHashMapUnmanaged(RequestViewGraph.Id, usize) = .empty,
    matches: std.AutoHashMapUnmanaged(MatchKey, *Match) = .empty,
    alternatives: RepresentationFacts.Supports,
    choices: std.AutoHashMapUnmanaged(ChoiceKey, Id) = .empty,
    decorations: std.AutoHashMapUnmanaged(DecorationKey, *Decoration) = .empty,
    environments: std.ArrayList(Environment) = .empty,
    families: std.ArrayList(Family) = .empty,
    productions: std.AutoHashMapUnmanaged(RequestViewGraph.Id, OriginId) = .empty,
    context_ancestry: std.AutoHashMapUnmanaged(InstanceId, SupportId) = .empty,
    metadata: std.ArrayList(Meta) = .empty,
    results: std.AutoHashMapUnmanaged(Query, Id) = .empty,
    active: std.AutoHashMapUnmanaged(Query, void) = .empty,
    spare_frames: std.ArrayList(Frame) = .empty,
    leaves: std.AutoHashMapUnmanaged(Leaf, Id) = .empty,
    boundaries: std.AutoHashMapUnmanaged(Opaque, Id) = .empty,
    overlays: std.AutoHashMapUnmanaged(Overlay, Id) = .empty,

    fn init(summaries: *RequestSummaries) !@This() {
        var self: @This() = .{ .gpa = summaries.gpa, .summaries = summaries, .seeds = Seeds.init(summaries.flow), .provenance = .init(summaries.gpa), .loop_origins = .init(summaries.gpa), .frames = .init(summaries.gpa), .alternatives = .init(summaries.gpa) };
        errdefer self.deinit();
        const ordinary = try self.add(.poison, .ordinary, .{ .recipe = .leaf });
        std.debug.assert(ordinary == .ordinary);
        for (summaries.flow.calls.items, 0..) |call, ordinal| {
            const result = call.result orelse continue;
            const view = summaries.flow.views.by_fact.get(result) orelse continue;
            std.debug.assert(!self.result_calls.contains(view));
            try self.result_calls.put(self.gpa, view, ordinal);
        }
        return self;
    }
    fn deinit(self: *@This()) void {
        self.seeds.deinit();
        self.provenance.deinit();
        self.loop_origins.deinit();
        self.context_loops.deinit(self.gpa);
        self.births.deinit(self.gpa);
        self.traces.deinit(self.gpa);
        self.frames.deinit();
        var type_contexts = self.type_contexts.keyIterator();
        while (type_contexts.next()) |key| freeTypeRequests(self.gpa, key.requests);
        self.type_contexts.deinit(self.gpa);
        self.annotation_owners.deinit(self.gpa);
        self.family_environments.deinit(self.gpa);
        self.call_environments.deinit(self.gpa);
        self.result_calls.deinit(self.gpa);
        var matches = self.matches.valueIterator();
        while (matches.next()) |entry| {
            entry.*.memo.deinit(self.gpa);
            self.gpa.destroy(entry.*);
        }
        self.matches.deinit(self.gpa);
        self.alternatives.deinit();
        self.choices.deinit(self.gpa);
        var decorations = self.decorations.valueIterator();
        while (decorations.next()) |decoration| {
            decoration.*.memo.deinit(self.gpa);
            self.gpa.destroy(decoration.*);
        }
        self.decorations.deinit(self.gpa);
        for (self.environments.items) |environment| self.gpa.free(environment.inputs);
        self.environments.deinit(self.gpa);
        for (self.families.items) |family| {
            self.gpa.free(family.variables);
            self.gpa.free(family.templates);
        }
        self.families.deinit(self.gpa);
        self.productions.deinit(self.gpa);
        self.context_ancestry.deinit(self.gpa);
        self.metadata.deinit(self.gpa);
        self.results.deinit(self.gpa);
        self.active.deinit(self.gpa);
        self.releaseFrames(&self.spare_frames);
        self.leaves.deinit(self.gpa);
        self.boundaries.deinit(self.gpa);
        self.overlays.deinit(self.gpa);
    }
    fn table(self: *@This()) *RequestProfiles {
        return &self.summaries.flow.out.builder.request_profiles;
    }
    fn ty(self: *@This(), id: Id) TypeId {
        return self.table().nodes.items(.logical_type)[id.index()];
    }
    fn mode(self: *@This(), id: Id) Mode {
        return if (id == .none) .unknown else self.table().nodes.items(.mode)[id.index()];
    }
    fn merge(a: Mode, b: Mode) Mode {
        return if (a == .requested or b == .requested) .requested else if (a == .unknown or b == .unknown) .unknown else .ordinary;
    }
    fn plain(self: *@This(), supplied: TypeId) TypeId {
        return RequestValues.ordinaryType(self.summaries.flow, supplied);
    }
    fn add(self: *@This(), supplied: TypeId, answer: Mode, meta: Meta) !Id {
        std.debug.assert(self.metadata.items.len == self.table().nodes.len);
        const id = try self.table().add(self.gpa, self.plain(supplied), answer);
        errdefer _ = self.table().nodes.pop();
        try self.metadata.append(self.gpa, meta);
        return id;
    }
    fn leaf(self: *@This(), supplied: TypeId, answer: Mode) !Id {
        const key: Leaf = .{ .ty = self.plain(supplied), .mode = answer };
        if (self.leaves.get(key)) |known| return known;
        const id = try self.add(key.ty, answer, .{ .recipe = if (answer == .unknown) .unavailable else .leaf });
        try self.leaves.put(self.gpa, key, id);
        return id;
    }
    fn numericLeaf(self: *@This(), supplied: TypeId) bool {
        const flow = self.summaries.flow;
        return switch (flow.out.pool.get(self.plain(supplied))) {
            .array => |array| switch (flow.out.pool.get(array.element)) {
                .integer, .float, .boolean, .unit, .never => true,
                else => false,
            },
            else => false,
        };
    }
    fn scalar(self: *@This(), supplied: TypeId) bool {
        return switch (self.summaries.flow.out.pool.get(self.plain(supplied))) {
            .integer, .float, .boolean, .unit, .never => true,
            else => false,
        };
    }
    fn unavailable(self: *@This(), supplied: TypeId) !Id {
        return self.leaf(supplied, if (self.scalar(supplied)) .ordinary else .unknown);
    }
    // A deliberately narrow negative proof: only primitive leaves and a
    // complete flat constructed record. Recursive/opaque/unknown structure is
    // not considered ordinary merely because its current root bit is false.
    fn flatOrdinary(self: *@This(), id: Id) !bool {
        if (id == .none) return false;
        if (id == .ordinary) return true;
        if (self.mode(id) != .ordinary) return false;
        const meta = self.metadata.items[id.index()];
        if (meta.recipe == .leaf) return self.numericLeaf(self.ty(id)) or self.scalar(self.ty(id));
        const base = if (meta.recipe == .overlay) meta.recipe.overlay.parent else id;
        if (base == .none or self.metadata.items[base.index()].recipe != .product) return false;
        const origin = self.metadata.items[base.index()].recipe.product;
        const view = self.summaries.flow.views.nodes.get(origin.view.index());
        const shape = self.summaries.flow.out.pool.get(self.ty(id));
        if (shape != .struct_ or view.fields.count() != shape.struct_.field_count) return false;
        var fields = view.fields.keyIterator();
        while (fields.next()) |step| {
            const child = try self.resolve(.{ .field = .{ .parent = id, .step = step.* } });
            if (child == .none or self.mode(child) != .ordinary) return false;
            if (child != .ordinary and self.metadata.items[child.index()].recipe != .leaf) return false;
            if (child != .ordinary and !self.numericLeaf(self.ty(child)) and !self.scalar(self.ty(child))) return false;
        }
        return true;
    }
    fn choice(self: *@This(), supplied: TypeId, inputs: []const Id) !Id {
        var root: SupportId = .empty;
        var answer: Mode = .ordinary;
        var ancestry_root: SupportId = .empty;
        var loop_root: SupportId = .empty;
        for (inputs) |provided| {
            const input = if (provided == .none) try self.unavailable(supplied) else provided;
            answer = merge(answer, self.mode(input));
            ancestry_root = try self.provenance.join(ancestry_root, self.metadata.items[input.index()].ancestry);
            loop_root = try self.loop_origins.join(loop_root, self.metadata.items[input.index()].loops);
            const recipe = self.metadata.items[input.index()].recipe;
            root = try self.alternatives.join(root, if (recipe == .alternatives) recipe.alternatives else try self.alternatives.input(@enumFromInt(@intFromEnum(input))));
        }
        if (root == .empty) return .none;
        switch (self.alternatives.parts(root)) {
            .origin => |origin| return @enumFromInt(@intFromEnum(origin)),
            else => {},
        }
        if (self.numericLeaf(supplied) or self.scalar(supplied)) return self.leaf(supplied, if (self.scalar(supplied)) .ordinary else answer);
        const key: ChoiceKey = .{ .ty = self.plain(supplied), .root = root };
        if (self.choices.get(key)) |known| return known;
        const id = try self.add(supplied, answer, .{ .recipe = .{ .alternatives = root }, .ancestry = ancestry_root, .loops = loop_root });
        try self.choices.put(self.gpa, key, id);
        return id;
    }

    // First prototype: close a same-logical-body recursive call after a
    // constructor production actually feeds itself. Free callers retain
    // distinct environments; this does not coalesce storage origins.
    fn typeContext(self: *@This(), logical: InstanceId, requests: []const TypeRequest) !TypeContextId {
        const key: TypeContext = .{ .logical = logical, .requests = requests };
        if (self.type_contexts.get(key)) |known| return known;
        const owned = try copyTypeRequests(self.gpa, requests);
        errdefer freeTypeRequests(self.gpa, owned);
        const id: TypeContextId = @enumFromInt(std.math.cast(u32, self.type_contexts.count()) orelse return error.OutOfMemory);
        try self.type_contexts.put(self.gpa, .{ .logical = logical, .requests = owned }, id);
        return id;
    }

    fn noteBirth(self: *@This(), target: InstanceId, caller: InstanceId, call: usize) !void {
        // Exploratory only: a repeated codegen key is not enough to prove
        // equivalence of unresolved incoming origin environments. General
        // publication requires independent call-binding identity here.
        if (self.births.contains(target)) return;
        const logical = self.summaries.flow.logical_origins.get(caller) orelse caller;
        const parent = self.traces.get(caller) orelse Trace{};
        const type_context = try self.typeContext(logical, self.summaries.flow.out.builder.instances.items[caller.index()].key.type_requests);
        const root = try self.frames.put(parent.root, type_context, caller);
        try self.births.put(self.gpa, target, .{ .caller = caller, .call = call });
        try self.traces.put(self.gpa, target, .{ .root = root, .depth = std.math.add(usize, parent.depth, 1) catch return error.OutOfMemory });
    }
    fn loops(self: *@This(), owner: InstanceId) !SupportId {
        if (self.context_loops.get(owner)) |known| return known;
        const key = self.summaries.flow.out.builder.instances.items[owner.index()].key;
        var root: SupportId = .empty;
        for (key.input_profiles) |profile| if (profile != .none) {
            root = try self.loop_origins.join(root, self.metadata.items[profile.index()].loops);
        };
        try self.context_loops.put(self.gpa, owner, root);
        return root;
    }
    fn environmentFor(self: *@This(), family: FamilyId, owner: InstanceId) !EnvironmentId {
        const key: EnvironmentKey = .{ .family = family, .owner = owner };
        if (self.family_environments.get(key)) |known| return known;
        const birth = self.births.get(owner) orelse @panic("prototype: matched recursive source environment has no checked call binding");
        const entry = self.families.items[@intFromEnum(family)];
        const inherited = self.environments.items[@intFromEnum(self.family_environments.get(.{ .family = family, .owner = entry.anchor }).?) - 1].loops;
        const id: EnvironmentId = @enumFromInt(std.math.cast(u32, self.environments.items.len + 1) orelse return error.OutOfMemory);
        try self.environments.append(self.gpa, .{ .owner = owner, .derived = .{ .family = family, .birth = birth }, .loops = inherited });
        try self.family_environments.put(self.gpa, key, id);
        return id;
    }
    fn matching(self: *@This(), root: SupportId, key: MatchKey) !SupportId {
        if (root == .empty) return .empty;
        const cached = self.matches.get(key) orelse create: {
            const value = try self.gpa.create(Match);
            errdefer self.gpa.destroy(value);
            value.* = .{};
            try self.matches.put(self.gpa, key, value);
            break :create value;
        };
        const Context = struct {
            profiles: *RequestProfileBuilder,
            key: MatchKey,
            pub fn resolve(context: @This(), origin: OriginId) std.mem.Allocator.Error!SupportId {
                const family = context.profiles.families.items[@intFromEnum(origin) - 1];
                return if (family.logical == context.key.logical and family.type_context == context.key.type_context and family.site == context.key.site and std.meta.eql(family.placement, context.key.placement)) context.profiles.loop_origins.input(origin) else .empty;
            }
        };
        return self.loop_origins.map(root, self.gpa, &cached.memo, Context{ .profiles = self, .key = key }, &cached.visits);
    }

    fn recursiveInputType(self: *@This(), profile: Id, fact: FactId) TypeId {
        if (profile != .none and profile != .ordinary) return self.ty(profile);
        // Synthetic call arguments still have logical types even when no
        // authored request view can describe their incoming value.
        const values = &self.summaries.flow.values;
        return values.typeOf(values.by_fact.get(fact).?);
    }

    fn bindRecursive(self: *@This(), owner: InstanceId, logical: InstanceId, call: *const RequestFlow.Call, type_requests: []const TypeRequest, profiles: []Id) !void {
        const flow = self.summaries.flow;
        const current_logical = flow.logical_origins.get(owner) orelse owner;
        const current_trace = self.traces.get(owner) orelse Trace{};
        const current_scope = try self.typeContext(current_logical, flow.out.builder.instances.items[owner.index()].key.type_requests);
        const target_scope = try self.typeContext(logical, type_requests);
        const anchor = if (current_scope == target_scope) owner else self.frames.get(current_trace.root, target_scope) orelse return;
        const current = flow.out.builder.instances.items[anchor.index()].key;
        const matched_families = try self.matching(try self.loops(owner), .{ .logical = logical, .type_context = target_scope, .site = call.sourceExpression().?, .placement = call.placement });
        if (matched_families != .empty) {
            for (profiles, 0..) |*profile, ordinal| {
                const shape = self.recursiveInputType(profile.*, call.arguments[ordinal]);
                profile.* = try self.resolve(.{ .registry = .{ .root = matched_families, .parameter = @intCast(ordinal), .ty = shape } });
            }
            return;
        }
        const inherited = try self.ancestry(anchor);
        const anchor_depth = (self.traces.get(anchor) orelse Trace{}).depth;
        var feedback = false;
        for (profiles) |profile| {
            if (profile == .none or profile == .ordinary) continue;
            var recipe = self.metadata.items[profile.index()].recipe;
            if (recipe == .overlay) {
                // A source annotation can stand alone. Without a parent
                // there is no product origin to bind as recursive feedback.
                const parent = recipe.overlay.parent;
                if (parent == .none) continue;
                recipe = self.metadata.items[parent.index()].recipe;
            }
            if (recipe != .product or recipe.product.environment != .none) continue;
            const origin = recipe.product.owner;
            const origin_logical = flow.logical_origins.get(origin) orelse origin;
            const origin_scope = try self.typeContext(origin_logical, flow.out.builder.instances.items[origin.index()].key.type_requests);
            const on_segment = origin == owner or self.frames.get(current_trace.root, origin_scope) == origin;
            const origin_depth = (self.traces.get(origin) orelse Trace{}).depth;
            if (on_segment and origin_depth >= anchor_depth and self.provenance.contains(inherited, try self.production(recipe.product.view))) feedback = true;
        }
        if (!feedback) return;
        var variables_owned = true;
        const variables = try self.gpa.alloc(Id, profiles.len);
        errdefer if (variables_owned) self.gpa.free(variables);
        var templates_owned = true;
        const templates = try self.gpa.alloc(Id, profiles.len);
        errdefer if (templates_owned) self.gpa.free(templates);
        @memset(templates, .none);
        const family_id: FamilyId = @enumFromInt(std.math.cast(u32, self.families.items.len) orelse return error.OutOfMemory);
        const family_loops = try self.loop_origins.join(try self.loops(anchor), try self.loop_origins.input(@enumFromInt(@as(u32, @intFromEnum(family_id)) + 1)));
        for (profiles, variables, 0..) |profile, *variable, ordinal| {
            variable.* = try self.add(self.recursiveInputType(profile, call.arguments[ordinal]), self.mode(profile), .{ .recipe = .{ .recurrence = .{ .family = family_id, .parameter = @intCast(ordinal) } }, .loops = family_loops });
        }
        var inputs_owned = true;
        const inputs = try self.gpa.alloc(Id, profiles.len);
        errdefer if (inputs_owned) self.gpa.free(inputs);
        for (inputs, variables, 0..) |*input, variable, ordinal| {
            const previous = if (ordinal < current.input_profiles.len) current.input_profiles[ordinal] else RequestProfileId.ordinary;
            input.* = try self.choice(self.ty(variable), &.{ previous, variable });
        }
        const environment: EnvironmentId = @enumFromInt(std.math.cast(u32, self.environments.items.len + 1) orelse return error.OutOfMemory);
        try self.environments.append(self.gpa, .{ .owner = anchor, .inputs = inputs, .loops = family_loops });
        inputs_owned = false;
        // Ownership is transferred before later recursive interpretation.
        try self.families.append(self.gpa, .{ .site = call.sourceExpression().?, .placement = call.placement, .logical = logical, .type_context = target_scope, .variables = variables, .templates = templates, .arguments = call.arguments, .environment = environment, .anchor = anchor });
        variables_owned = false;
        templates_owned = false;
        try self.family_environments.put(self.gpa, .{ .family = family_id, .owner = anchor }, environment);
        const template_environment = try self.environmentFor(family_id, owner);
        self.families.items[@intFromEnum(family_id)].environment = template_environment;
        for (call.arguments, 0..) |fact, ordinal| {
            const view = flow.views.by_fact.get(fact) orelse continue;
            const template = try self.resolve(.{ .source = .{ .view = view, .owner = owner, .environment = template_environment } });
            self.families.items[@intFromEnum(family_id)].templates[ordinal] = template;
            if (template != .none) self.table().nodes.items(.mode)[variables[ordinal].index()] = self.mode(template);
        }
        @memcpy(profiles, variables);
    }

    fn annotation(self: *@This(), parent: Id, supplied: TypeId, extra: SupportId) std.mem.Allocator.Error!Id {
        if (extra == .empty) return parent;
        const shape = self.plain(supplied);
        const held = if (parent == .none) SupportId.empty else self.metadata.items[parent.index()].seeds;
        const joined = try self.seeds.store.join(held, extra);
        if (parent != .none and joined == held) return parent;
        const request = try self.seeds.mode(joined, shape);
        const answer = merge(self.mode(parent), request);
        if (self.numericLeaf(shape) or self.scalar(shape)) return self.leaf(shape, if (self.scalar(shape)) .ordinary else answer);
        const base = if (parent != .none and self.metadata.items[parent.index()].recipe == .overlay) self.metadata.items[parent.index()].recipe.overlay.parent else parent;
        if (base != .none and self.metadata.items[base.index()].recipe == .alternatives) {
            const decoration_key: DecorationKey = .{ .ty = shape, .seeds = joined };
            const decoration = self.decorations.get(decoration_key) orelse create: {
                const made = try self.gpa.create(Decoration);
                errdefer self.gpa.destroy(made);
                made.* = .{};
                try self.decorations.put(self.gpa, decoration_key, made);
                break :create made;
            };
            const Context = struct {
                profiles: *RequestProfileBuilder,
                ty: TypeId,
                seeds: SupportId,
                pub fn resolve(context: @This(), origin: OriginId) std.mem.Allocator.Error!SupportId {
                    const decorated = try context.profiles.annotation(@enumFromInt(@intFromEnum(origin)), context.ty, context.seeds);
                    const recipe = context.profiles.metadata.items[decorated.index()].recipe;
                    return if (recipe == .alternatives) recipe.alternatives else context.profiles.alternatives.input(@enumFromInt(@intFromEnum(decorated)));
                }
            };
            const root = try self.alternatives.map(self.metadata.items[base.index()].recipe.alternatives, self.gpa, &decoration.memo, Context{ .profiles = self, .ty = shape, .seeds = joined }, &decoration.visits);
            switch (self.alternatives.parts(root)) {
                .origin => |origin| return @enumFromInt(@intFromEnum(origin)),
                else => {},
            }
            const choice_key: ChoiceKey = .{ .ty = shape, .root = root };
            if (self.choices.get(choice_key)) |known| return known;
            const result = try self.add(shape, answer, .{ .recipe = .{ .alternatives = root }, .ancestry = self.metadata.items[base.index()].ancestry, .loops = self.metadata.items[base.index()].loops });
            try self.choices.put(self.gpa, choice_key, result);
            return result;
        }
        const key: Overlay = .{ .parent = base, .ty = shape, .seeds = joined };
        if (self.overlays.get(key)) |known| return known;
        const id = try self.add(shape, answer, .{ .recipe = .{ .overlay = key }, .seeds = joined, .ancestry = if (base == .none) .empty else self.metadata.items[base.index()].ancestry, .loops = if (base == .none) .empty else self.metadata.items[base.index()].loops });
        try self.overlays.put(self.gpa, key, id);
        return id;
    }
    fn opaqueProfile(self: *@This(), key: Opaque) !Id {
        if (self.boundaries.get(key)) |known| return known;
        const answer = merge(key.base, try self.seeds.mode(key.seeds, key.ty));
        const id = if (self.numericLeaf(key.ty) or self.scalar(key.ty))
            try self.leaf(key.ty, if (self.scalar(key.ty)) .ordinary else answer)
        else
            try self.add(key.ty, answer, .{ .recipe = .{ .boundary = key }, .seeds = key.seeds });
        try self.boundaries.put(self.gpa, key, id);
        return id;
    }
    fn ancestry(self: *@This(), owner: InstanceId) !SupportId {
        if (self.context_ancestry.get(owner)) |known| return known;
        var root: SupportId = .empty;
        const key = self.summaries.flow.out.builder.instances.items[owner.index()].key;
        for (key.input_profiles) |profile| if (profile != .none) {
            root = try self.provenance.join(root, self.metadata.items[profile.index()].ancestry);
        };
        try self.context_ancestry.put(self.gpa, owner, root);
        return root;
    }
    fn production(self: *@This(), view: RequestViewGraph.Id) !OriginId {
        if (self.productions.get(view)) |known| return known;
        const id: OriginId = @enumFromInt(std.math.cast(u32, self.productions.count() + 1) orelse return error.OutOfMemory);
        try self.productions.put(self.gpa, view, id);
        return id;
    }
    // Written annotations ask only for lexical type-request substitution.
    // Their identity is independent of the runtime input profile or storage origin.
    fn annotationOwner(self: *@This(), owner: InstanceId) !InstanceId {
        const flow = self.summaries.flow;
        const logical = flow.logical_origins.get(owner) orelse owner;
        const context = try self.typeContext(logical, flow.out.builder.instances.items[owner.index()].key.type_requests);
        const entry = try self.annotation_owners.getOrPut(self.gpa, context);
        if (!entry.found_existing) entry.value_ptr.* = owner;
        return entry.value_ptr.*;
    }
    fn callEnvironment(self: *@This(), binding: CallBinding, target: InstanceId) !EnvironmentId {
        if (self.call_environments.get(binding)) |known| return known;
        const id: EnvironmentId = @enumFromInt(std.math.cast(u32, self.environments.items.len + 1) orelse return error.OutOfMemory);
        try self.environments.append(self.gpa, .{ .owner = target, .call = binding });
        errdefer _ = self.environments.pop();
        try self.call_environments.put(self.gpa, binding, id);
        return id;
    }
    fn source(self: *@This(), owner: InstanceId, fact: RepresentationFacts.FactId) !Id {
        const view = self.summaries.flow.views.by_fact.get(fact) orelse return .none;
        return self.resolve(.{ .source = .{ .view = view, .owner = owner } });
    }
    fn selected(self: *@This(), root: Id, path: []const ComponentProjection) !Id {
        var at = root;
        for (path) |step| {
            if (at == .none) return .none;
            at = try self.resolve(.{ .field = .{ .parent = at, .step = step } });
        }
        return at;
    }
    fn prepare(self: *@This(), frame: *Frame) !void {
        const flow = self.summaries.flow;
        switch (frame.query) {
            .source => |query| {
                const view = flow.views.nodes.get(query.view.index());
                const fixed = if (view.seeds.items.len == 0) SupportId.empty else try self.seeds.written(view.seeds.items, try self.annotationOwner(query.owner));
                switch (view.kind) {
                    .input => {
                        const key = flow.out.builder.instances.items[query.owner.index()].key;
                        if (query.environment != .none) {
                            const environment = self.environments.items[@intFromEnum(query.environment) - 1];
                            if (environment.call) |binding| {
                                const site = flow.calls.items[binding.call];
                                if (view.parameter >= site.arguments.len) {
                                    frame.direct = try self.annotation(try self.unavailable(view.ty), view.ty, fixed);
                                    return;
                                }
                                const actual = flow.views.by_fact.get(site.arguments[view.parameter]) orelse {
                                    frame.direct = try self.annotation(try self.unavailable(view.ty), view.ty, fixed);
                                    return;
                                };
                                try frame.dependencies.append(self.gpa, .{ .source = .{ .view = actual, .owner = binding.caller, .environment = binding.environment } });
                                return;
                            }
                            if (environment.derived) |derived| {
                                const actual_call = flow.calls.items[derived.birth.call];
                                if (view.parameter >= actual_call.arguments.len) {
                                    frame.direct = try self.annotation(try self.unavailable(view.ty), view.ty, fixed);
                                    return;
                                }
                                const actual = flow.views.by_fact.get(actual_call.arguments[view.parameter]) orelse {
                                    frame.direct = try self.annotation(try self.unavailable(view.ty), view.ty, fixed);
                                    return;
                                };
                                try frame.dependencies.append(self.gpa, .{ .source = .{ .view = actual, .owner = derived.birth.caller, .environment = try self.environmentFor(derived.family, derived.birth.caller) } });
                                return;
                            }
                        }
                        const inputs = if (query.environment == .none) key.input_profiles else self.environments.items[@intFromEnum(query.environment) - 1].inputs;
                        const base = if (view.parameter < inputs.len) inputs[view.parameter] else null;
                        frame.direct = if (base) |profile|
                            try self.annotation(profile, view.ty, fixed)
                        else
                            try self.opaqueProfile(.{ .boundary = query.view, .owner = query.owner, .ty = self.plain(view.ty), .seeds = fixed, .base = if (view.parameter < key.representations.len and key.representations[view.parameter]) .requested else .ordinary });
                    },
                    .product => {
                        const inherited = try self.ancestry(query.owner);
                        const site = try self.production(query.view);
                        // Local products stay exact. Only an actual recursive
                        // call binder may create a regular production.
                        frame.direct = try self.add(view.ty, .ordinary, .{ .recipe = .{ .product = query }, .seeds = fixed, .ancestry = try self.provenance.join(inherited, try self.provenance.input(site)), .loops = if (query.environment == .none) try self.loops(query.owner) else self.environments.items[@intFromEnum(query.environment) - 1].loops });
                    },
                    .ordinary => frame.direct = try self.annotation(try self.leaf(view.ty, .ordinary), view.ty, fixed),
                    .unknown => {
                        if (self.numericLeaf(view.ty)) if (self.result_calls.get(query.view)) |ordinal| {
                            const call = flow.calls.items[ordinal];
                            const facts = flow.out.builder.representation_facts.get(call.logical).?;
                            // First bounded transfer: a checked source leaf body has no
                            // recursive/callee substitution and no unresolved type input.
                            // All other result routes keep their existing unknown answer.
                            if (self.summaries.body_calls[call.logical.index()].items.len == 0 and facts.type_parameters.count() == 0 and facts.results.items.len != 0) {
                                if (flow.views.by_fact.get(facts.results.items[0])) |returned| {
                                    const environment = try self.callEnvironment(.{ .caller = query.owner, .environment = query.environment, .call = ordinal }, call.logical);
                                    try frame.dependencies.append(self.gpa, .{ .source = .{ .view = returned, .owner = call.logical, .environment = environment } });
                                    return;
                                }
                            }
                        };
                        frame.direct = try self.annotation(try self.unavailable(view.ty), view.ty, fixed);
                    },
                    .unsupported => frame.direct = try self.annotation(try self.unavailable(view.ty), view.ty, fixed),
                    .selected => try frame.dependencies.append(self.gpa, .{ .source = .{ .view = view.parent.?, .owner = query.owner, .environment = query.environment } }),
                    .forward, .range => {
                        for (view.sources.items) |input| {
                            try frame.dependencies.append(self.gpa, .{ .source = .{ .view = input, .owner = query.owner, .environment = query.environment } });
                        }
                        if (view.kind == .range)
                            try frame.dependencies.append(self.gpa, .{ .source = .{ .view = view.parent.?, .owner = query.owner, .environment = query.environment } });
                    },
                    .borrowed => {
                        if (view.parent) |target| try frame.dependencies.append(self.gpa, .{ .source = .{ .view = target, .owner = query.owner, .environment = query.environment } });
                        for (view.sources.items) |input| try frame.dependencies.append(self.gpa, .{ .source = .{ .view = input, .owner = query.owner, .environment = query.environment } });
                    },
                }
            },
            .field => |query| {
                // Compile-time type argument ports are answered by the
                // existing type-input summary, not a runtime value profile.
                if (query.step == .type_argument) {
                    frame.direct = .none;
                    return;
                }
                if (query.parent == .ordinary) {
                    frame.direct = .ordinary;
                    return;
                }
                if (query.parent == .none) {
                    frame.direct = .none;
                    return;
                }
                if (self.table().nodes.items(.fields)[query.parent.index()].get(query.step)) |known| {
                    frame.direct = known;
                    return;
                }
                const meta = self.metadata.items[query.parent.index()];
                const parent = self.ty(query.parent);
                const child = Seeds.childType(flow, parent, query.step) orelse {
                    frame.direct = .none;
                    return;
                };
                const fixed = try self.seeds.projected(meta.seeds, parent, query.step);
                switch (meta.recipe) {
                    .boundary => |key| frame.direct = try self.opaqueProfile(.{ .boundary = key.boundary, .owner = key.owner, .ty = self.plain(child), .seeds = fixed, .base = .ordinary }),
                    .product => |origin| {
                        const view = flow.views.nodes.get(origin.view.index());
                        if (view.fields.get(query.step)) |value|
                            try frame.dependencies.append(self.gpa, .{ .source = .{ .view = value, .owner = origin.owner, .environment = origin.environment } })
                        else
                            frame.direct = try self.annotation(try self.unavailable(child), child, fixed);
                    },
                    .overlay => |overlay| try frame.dependencies.append(self.gpa, .{ .field = .{ .parent = overlay.parent, .step = query.step } }),
                    .alternatives => |root| try frame.dependencies.append(self.gpa, .{ .alternatives = .{ .root = root, .step = query.step, .parent_type = parent } }),
                    .recurrence => |recurrence| {
                        const family = self.families.items[@intFromEnum(recurrence.family)];
                        const template = family.templates[recurrence.parameter];
                        if (template != .none) {
                            try frame.dependencies.append(self.gpa, .{ .field = .{ .parent = template, .step = query.step } });
                        } else {
                            const environment = self.environments.items[@intFromEnum(family.environment) - 1];
                            const argument = flow.views.by_fact.get(family.arguments[recurrence.parameter]) orelse {
                                frame.direct = try self.annotation(try self.unavailable(child), child, fixed);
                                return;
                            };
                            try frame.dependencies.append(self.gpa, .{ .source = .{ .view = argument, .owner = environment.owner, .environment = family.environment } });
                            frame.project_after = true;
                        }
                    },
                    .leaf => frame.direct = try self.annotation(try self.leaf(child, if (self.scalar(child)) .ordinary else .unknown), child, fixed),
                    .unavailable => frame.direct = try self.annotation(try self.unavailable(child), child, fixed),
                }
            },
            .registry => |query| switch (self.loop_origins.parts(query.root)) {
                .empty => unreachable,
                .origin => |origin| frame.direct = self.families.items[@intFromEnum(origin) - 1].variables[query.parameter],
                .branch => |branch| {
                    try frame.dependencies.append(self.gpa, .{ .registry = .{ .root = branch.zero, .parameter = query.parameter, .ty = query.ty } });
                    try frame.dependencies.append(self.gpa, .{ .registry = .{ .root = branch.one, .parameter = query.parameter, .ty = query.ty } });
                },
            },
            .alternatives => |query| switch (self.alternatives.parts(query.root)) {
                .empty => unreachable,
                .origin => |origin| try frame.dependencies.append(self.gpa, .{ .field = .{ .parent = @enumFromInt(@intFromEnum(origin)), .step = query.step } }),
                .branch => |branch| {
                    try frame.dependencies.append(self.gpa, .{ .alternatives = .{ .root = branch.zero, .step = query.step, .parent_type = query.parent_type } });
                    try frame.dependencies.append(self.gpa, .{ .alternatives = .{ .root = branch.one, .step = query.step, .parent_type = query.parent_type } });
                },
            },
        }
    }
    fn finish(self: *@This(), query: Query, answers: []const Id) !Id {
        const flow = self.summaries.flow;
        switch (query) {
            .source => |source_query| {
                const view = flow.views.nodes.get(source_query.view.index());
                const fixed = if (view.seeds.items.len == 0) SupportId.empty else try self.seeds.written(view.seeds.items, try self.annotationOwner(source_query.owner));
                const inputs = if (view.kind == .range) answers[0 .. answers.len - 1] else answers;
                var base: Id = .none;
                if (view.kind == .selected) {
                    std.debug.assert(answers.len == 2);
                    base = answers[1];
                } else {
                    var different = false;
                    var have_source = false;
                    for (inputs) |answer| {
                        if (!have_source) {
                            base = answer;
                            have_source = true;
                        } else if (base != answer) different = true;
                    }
                    if (view.kind == .borrowed and view.parent == null) different = true;
                    if (different) {
                        if (self.numericLeaf(view.ty) or self.scalar(view.ty)) {
                            var merged: Mode = .ordinary;
                            for (inputs) |answer| merged = merge(merged, self.mode(answer));
                            if (view.kind == .borrowed and view.parent == null) merged = merge(merged, .unknown);
                            base = try self.leaf(view.ty, merged);
                        } else base = try self.choice(view.ty, inputs);
                    }
                }
                if (view.kind == .range) {
                    const intent = self.mode(answers[answers.len - 1]);
                    if (base == .none) {
                        base = try self.leaf(view.ty, intent);
                    } else {
                        const request = switch (intent) {
                            .ordinary => SupportId.empty,
                            .unknown => try self.seeds.leaf(.unknown),
                            .requested => try self.seeds.store.input(.constant),
                        };
                        base = try self.annotation(base, view.ty, request);
                    }
                }
                return self.annotation(base, view.ty, fixed);
            },
            .registry => |registry| return self.choice(registry.ty, answers),
            .alternatives => |alternatives| {
                const child = Seeds.childType(flow, alternatives.parent_type, alternatives.step) orelse return .none;
                return self.choice(child, answers);
            },
            .field => |field| {
                std.debug.assert(answers.len == 1 or answers.len == 2);
                const parent = self.ty(field.parent);
                const child = Seeds.childType(flow, parent, field.step) orelse return .none;
                const fixed = try self.seeds.projected(self.metadata.items[field.parent.index()].seeds, parent, field.step);
                return self.annotation(answers[answers.len - 1], child, fixed);
            },
        }
    }
    fn releaseFrames(self: *@This(), frames: *std.ArrayList(Frame)) void {
        for (frames.items) |*frame| {
            frame.dependencies.deinit(self.gpa);
            frame.answers.deinit(self.gpa);
        }
        frames.deinit(self.gpa);
    }

    fn pushFrame(self: *@This(), frames: *std.ArrayList(Frame), depth: usize, query: Query) !void {
        if (depth == frames.items.len) return frames.append(self.gpa, .{ .query = query });
        const slot = &frames.items[depth];
        var dependencies = slot.dependencies;
        var answers = slot.answers;
        dependencies.clearRetainingCapacity();
        answers.clearRetainingCapacity();
        slot.* = .{ .query = query, .dependencies = dependencies, .answers = answers };
    }

    fn resolve(self: *@This(), root: Query) std.mem.Allocator.Error!Id {
        if (self.results.get(root)) |known| return known;
        // A nested query owns a separate stack. Reuse the largest completed
        // stack across roots, with one pair of work buffers per live depth.
        var frames = self.spare_frames;
        self.spare_frames = .empty;
        defer {
            if (frames.items.len > self.spare_frames.items.len) std.mem.swap(std.ArrayList(Frame), &frames, &self.spare_frames);
            self.releaseFrames(&frames);
        }
        try self.pushFrame(&frames, 0, root);
        var depth: usize = 1;
        while (depth != 0) {
            const top = depth - 1;
            if (!frames.items[top].entered) {
                frames.items[top].entered = true;
                const query = frames.items[top].query;
                if (self.active.contains(query)) {
                    frames.items[top].direct = .none;
                } else {
                    try self.active.put(self.gpa, query, {});
                    frames.items[top].active = true;
                    try self.prepare(&frames.items[top]);
                }
            }
            if (frames.items[top].direct == null and frames.items[top].cursor < frames.items[top].dependencies.items.len) {
                const dependency = frames.items[top].dependencies.items[frames.items[top].cursor];
                if (self.results.get(dependency)) |known| {
                    try frames.items[top].answers.append(self.gpa, known);
                    frames.items[top].cursor += 1;
                } else {
                    try self.pushFrame(&frames, depth, dependency);
                    depth += 1;
                }
                continue;
            }
            if (frames.items[top].direct == null and frames.items[top].project_after) {
                frames.items[top].project_after = false;
                try frames.items[top].dependencies.append(self.gpa, .{ .field = .{ .parent = frames.items[top].answers.items[0], .step = frames.items[top].query.field.step } });
                continue;
            }
            if (frames.items[top].direct == null and frames.items[top].query == .source and frames.items[top].dependencies.items.len == 1) {
                const view = self.summaries.flow.views.nodes.get(frames.items[top].query.source.view.index());
                if (view.kind == .selected) {
                    try frames.items[top].dependencies.append(self.gpa, .{ .field = .{ .parent = frames.items[top].answers.items[0], .step = view.projection } });
                    continue;
                }
            }
            const leaving = frames.items[top];
            depth -= 1;
            const result = leaving.direct orelse try self.finish(leaving.query, leaving.answers.items);
            if (leaving.active) {
                const removed = self.active.remove(leaving.query);
                std.debug.assert(removed);
            }
            try self.results.put(self.gpa, leaving.query, result);
            if (leaving.query == .field and leaving.query.field.parent != .none)
                try self.table().nodes.items(.fields)[leaving.query.field.parent.index()].put(self.gpa, leaving.query.field.step, result);
        }
        return self.results.get(root).?;
    }
};

fn requestOwnerNameOwnership(gpa: std.mem.Allocator, program: *const ExpandedProgram, resolution: *const Resolution, typing: *const Typing, own: DeclId, left: DeclId, right: DeclId) !void {
    var names: TypeRequestOwnerNames = .{ .program = program, .resolution = resolution };
    defer names.deinit(gpa);
    var pool = try Typing.Builder.reopen(gpa, typing);
    defer pool.deinit();
    const scope = names.scope(.{ .declaration = own }, &pool);
    // The context borrows the live builder, not a pool slice invalidated by
    // symbol construction interning another substituted type.
    for (1..65) |width| _ = try pool.arrayOf(.u8, @intCast(width));
    const requests = [_]TypeRequest{
        .{ .parameter = .{ .owner = right, .ordinal = 0 }, .path = &.{} },
        .{ .parameter = .{ .owner = left, .ordinal = 0 }, .path = &.{.element} },
    };
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(gpa);
    try appendTypeRequests(gpa, &out, &requests, scope);
    const first = try names.declaration(gpa, &pool.view(), left);
    const again = try names.declaration(gpa, &pool.view(), left);
    try testing.expectEqual(first.ptr, again.ptr);
    try testing.expectEqual(@as(u32, 2), names.names.count());
    try testing.expect(std.mem.indexOf(u8, out.items, ";_alpha") != null);
    try testing.expect(std.mem.indexOf(u8, out.items, ";_beta") != null);
    try testing.expect(std.mem.indexOf(u8, out.items, ";_alpha").? < std.mem.indexOf(u8, out.items, ";_beta").?);
}

fn callableSourcePatternOwnership(gpa: std.mem.Allocator) !void {
    var patterns: RequestPatterns = .{};
    defer patterns.deinit(gpa);
    const array = try patterns.array(gpa, true, .ordinary);
    const input = try patterns.callable(gpa, &.{ array, .ordinary });
    const output = try patterns.callable(gpa, &.{ .ordinary, array });
    try std.testing.expect(input != output);
    try std.testing.expectEqual(output, try patterns.callable(gpa, &.{ .ordinary, array }));
    try std.testing.expectEqual(@as(?RequestPatterns.Id, .ordinary), patterns.callableResult(input));
    try std.testing.expectEqual(@as(?RequestPatterns.Id, array), patterns.callableResult(output));
    try std.testing.expectEqual(RequestPatterns.Id.ordinary, try patterns.callable(gpa, &.{ .ordinary, .ordinary }));
    const tuple = try patterns.nominal(gpa, .none, &.{ .ordinary, array });
    try std.testing.expect(output != tuple);
    try std.testing.expect(patterns.callableResult(tuple) == null);
}

test "a symbol's route is the prefix its alphabet allows, and the separator follows it" {
    // The shapes that met under dots alone read apart at the first step: the
    // prefix in the route alphabet, and what follows it.
    const pairs = [_][2][]const u8{
        .{ ";_1.helper", "_1;helper" },
        .{ "A;;_1[W].size", "A;_1;W.size" },
        .{ "_1;_2.helper", "_1._2;helper" },
        .{ ";Cell._1[_2]", "Cell;;_1._2" },
    };
    for (pairs) |pair| {
        const left = std.mem.indexOfNone(u8, pair[0], route_alphabet).?;
        const right = std.mem.indexOfNone(u8, pair[1], route_alphabet).?;
        const same_prefix = std.mem.eql(u8, pair[0][0..left], pair[1][0..right]);
        const rest_left = pair[0][left + 1 ..];
        const rest_right = pair[1][right + 1 ..];
        const second_left = std.mem.indexOfNone(u8, rest_left, route_alphabet);
        const second_right = std.mem.indexOfNone(u8, rest_right, route_alphabet);
        try testing.expect(!same_prefix or !std.meta.eql(second_left, second_right) or
            !std.mem.eql(u8, rest_left, rest_right));
    }
}

test "no generated body's symbol reads as a declaration's" {
    for (std.enums.values(Kind)) |kind| {
        const name = @tagName(kind);
        // The kind is spelled in the route alphabet, so the first byte of the
        // symbol outside it is the `@` after the kind; a declaration's route
        // is ended by `;` there instead.
        try testing.expect(std.mem.indexOfNone(u8, name, route_alphabet) == null);
        // The one type spelling that puts `@` after a name, a closure type,
        // which may head a declaration's symbol, is named by no kind.
        try testing.expect(!std.mem.eql(u8, name, types_mod.closure_type_mark[0 .. types_mod.closure_type_mark.len - 1]));
    }

    var builder = try Typing.Builder.init(testing.allocator);
    defer builder.deinit();
    for (std.enums.values(Kind)) |kind| {
        const identity: Identity = if (kind == .closure_release or kind == .closure_entry or kind == .closure_settle) .{ .type = .u8 } else .{ .closure = .at(0) };
        var spelled: std.ArrayList(u8) = .empty;
        defer spelled.deinit(testing.allocator);
        try spellGenerated(testing.allocator, &spelled, kind, identity, &.{}, .poison, &.{}, &builder);
        const name = spelled.items;
        const at = std.mem.indexOfNone(u8, name, route_alphabet).?;
        try testing.expectEqualStrings(@tagName(kind), name[0..at]);
        try testing.expectEqual(@as(u8, '@'), name[at]);
    }
}

test "a default's text in a type spelling does not end the list it sits in" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // Two functions whose aggregate defaults are spelled with a `;` after
    // every part, each instantiated as the argument of one generic. A default
    // string's text, which may hold `[` and `]` as well, is in the corpus case
    // that loads the library. Counting separators by character misreads both
    // symbols; the type grammar does not.
    const source: @import("../support/source.zig").Source = .{ .path = "defaults.lin", .text =
        \\@copyable
        \\struct P { a: UInt8, b: UInt8 }
        \\fn greet(p: P = P { a = 1, b = 2 }) -> UInt8 { p.a + p.b }
        \\fn hail(p: P = P { a = 2, b = 1 }) -> UInt8 { p.a + p.b }
        \\fn id[T](sink t: T) -> T { t }
        \\fn main() -> UInt8 {
        \\    let f = id(greet)
        \\    let g = id(hail)
        \\    f() + g() - 6
        \\}
    };
    var interner: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
    var typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
    var disposals = try @import("../ownership/check.zig").checkTree(gpa, &resolved, &typing, &sink);
    defer disposals.deinit(gpa);
    var instances = try instantiate(gpa, &resolved.expanded, &resolved.resolution, &typing, &disposals, &sink, .program);
    defer instances.deinit();
    try testing.expectEqual(@as(u32, 0), sink.error_count);

    var ids: std.ArrayList([]const u8) = .empty;
    const table = instances.table();
    for (0..table.count()) |i| {
        const name = table.get(.at(@intCast(i))).name;
        if (std.mem.startsWith(u8, name, ";id[")) try ids.append(gpa, name);
    }
    try testing.expectEqual(@as(usize, 2), ids.items.len);
    try testing.expect(!std.mem.eql(u8, ids.items[0], ids.items[1]));
    for (ids.items) |name| {
        // The type spelling the argument list holds carries the default's
        // encoding, so it holds `;` outside any bracket of its own: a
        // separator is not what ends a part of a symbol.
        const argument = name[";id[".len .. name.len - 1];
        var depth: isize = 0;
        var outside: usize = 0;
        for (argument) |c| switch (c) {
            '[' => depth += 1,
            ']' => depth -= 1,
            ';' => if (depth <= 0) {
                outside += 1;
            },
            else => {},
        };
        try testing.expect(outside > 1);
        try testing.expect(symbol_names.holds(name));
    }
}

test "duplicate generic requests retain one symbol without allocating" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "instances.lin", .text =
        \\@copyable
        \\type Quantity = UInt8
        \\fn identity[T: Copyable](value: T) -> T { copy(value) }
        \\struct Holder[T] { value: T }
        \\impl[T: Copyable] Holder[T] { fn get(self: Self) -> T { copy(self.value) } }
        \\fn main() -> UInt8 {
        \\    let value = Quantity(7)
        \\    let _ = identity(value)
        \\    let _ = identity(value)
        \\    let _ = identity(true)
        \\    let a: Holder[UInt8] = .{ value = 7 }
        \\    let b: Holder[Bool] = .{ value = true }
        \\    let _ = a.get()
        \\    let _ = a.get()
        \\    let _ = b.get()
        \\    0
        \\}
    };
    var interner: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
    var typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
    var disposals = try @import("../ownership/check.zig").checkTree(gpa, &resolved, &typing, &sink);
    defer disposals.deinit(gpa);
    var instances = try instantiate(gpa, &resolved.expanded, &resolved.resolution, &typing, &disposals, &sink, .program);
    defer instances.deinit();
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const table = instances.table();
    try testing.expectEqual(@as(u32, 5), table.count());
    const first = table.get(.at(1));
    const other = table.get(.at(2));
    try testing.expectEqual(first.key.body.declaration, other.key.body.declaration);
    try testing.expect(!std.mem.eql(TypeId, first.key.args, other.key.args));
    try testing.expect(!std.mem.eql(u8, first.name, other.name));
    try testing.expectEqual(InstanceId.at(1), table.lookup(first.key.body.declaration, first.key.args, first.key.self_ty, first.key.impl_args).?);
    try testing.expectEqual(@as(?InstanceId, null), table.lookup(.none, first.key.args, first.key.self_ty, first.key.impl_args));

    const receiver_a = table.get(.at(3));
    const receiver_b = table.get(.at(4));
    try testing.expectEqual(receiver_a.key.body.declaration, receiver_b.key.body.declaration);
    try testing.expect(receiver_a.key.self_ty != receiver_b.key.self_ty);
    try testing.expect(!std.mem.eql(u8, receiver_a.name, receiver_b.name));
    try testing.expectEqual(InstanceId.at(3), table.lookup(receiver_a.key.body.declaration, receiver_a.key.args, receiver_a.key.self_ty, receiver_a.key.impl_args).?);

    // An existing identity and its retained symbol survive when no further
    // allocation is available, including after discovery seals its type pool.
    var failing = testing.FailingAllocator.init(gpa, .{ .fail_index = 0 });
    instances.builder.gpa = failing.allocator();
    defer instances.builder.gpa = gpa;
    const duplicate = try instances.builder.intern(
        first.key,
        &resolved.expanded,
        &instances.pool,
    );
    try testing.expect(!duplicate.fresh);
    try testing.expectEqual(InstanceId.at(1), duplicate.id);
    try testing.expectEqual(first.name.ptr, instances.table().get(duplicate.id).name.ptr);
    try testing.expectEqual(@as(u32, 5), instances.table().count());
}

test "cached raw access identities exclude unrelated declarations" {
    const accesses: RawAccesses = .{
        .store = DeclId.at(1),
        .load = DeclId.at(2),
        .store8 = DeclId.at(3),
        .load8 = DeclId.at(4),
    };

    for ([_]DeclId{
        DeclId.at(1),
        DeclId.at(2),
        DeclId.at(3),
        DeclId.at(4),
    }) |intrinsic| try testing.expect(accesses.contains(intrinsic));
    try testing.expect(!accesses.contains(DeclId.at(6)));
    try testing.expect(!accesses.contains(DeclId.none));
}

test "discovery hands off concrete implementation selections without another lookup" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "selection.lin", .text =
        \\struct Meter {}
        \\trait Value { fn value(self: Self) -> UInt8 }
        \\impl Value for Meter { fn value(_self: Self) -> UInt8 { 7 } }
        \\fn main() -> UInt8 {
        \\    let meter: Meter = .{}
        \\    meter.value()
        \\}
    };
    var interner: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
    var typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
    var disposals = try @import("../ownership/check.zig").checkTree(gpa, &resolved, &typing, &sink);
    defer disposals.deinit(gpa);
    var without_search = typing;
    without_search.impl_index.chained.heads.restart();
    var instances = try instantiate(gpa, &resolved.expanded, &resolved.resolution, &without_search, &disposals, &sink, .program);
    defer instances.deinit();
    try testing.expectEqual(@as(u32, 0), sink.error_count);

    const table = instances.table();
    var checked = false;
    for (typing.implementations) |implementation| {
        if (implementation.isAmbient() or implementation.trait == types_mod.Implementation.no_trait) continue;
        const selected = table.selectedImplementation(DeclId.at(implementation.trait), &.{}, implementation.ty).?;
        try testing.expectEqual(implementation.decl, selected.decl);
        checked = true;
    }
    try testing.expect(checked);

    // Keep the implementation rows, but make their search index answer no
    // queries. Emission must consume discovery's selections without solving.
    var module = try @import("../mir/lower.zig").lower(gpa, &resolved.expanded, &resolved.resolution, &without_search, &instances, &disposals, &sink, .program);
    defer module.deinit(gpa);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    try testing.expectEqual(@as(usize, 2), module.functions.len);
}

test "an inherent head is keyed by the enclosing implementation, and a member outside one has none" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "head.lin", .text =
        \\struct Meter {}
        \\struct Holder[T] { value: T }
        \\impl Meter { fn read(_self: Self) -> UInt8 { 7 } }
        \\impl[T] Holder[T] { fn first(_self: Self) -> UInt8 { 1 } }
        \\fn plain() -> UInt8 { 3 }
        \\fn main() -> UInt8 { plain() }
    };
    var interner: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
    var typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
    // Every implementation applies to every receiver, so the answer under test
    // is the one `inherentHead` itself gives.
    const Applies = struct {
        fn of(_: @This(), _: types_mod.ImplementationId, _: TypeId) error{}!?[]const TypeId {
            return &.{};
        }
    };
    const ast_view = &ast;
    var found_read = false;
    var found_first = false;
    var found_plain = false;
    for (0..ast_view.declCount()) |index| {
        const decl = DeclId.at(@intCast(index));
        if (ast_view.declTag(decl) != .function) continue;
        const name = ast_view.tokenText(ast_view.declName(decl));
        const head = try inherentHead(ast_view, &typing, decl, .u8, Applies{});
        if (std.mem.eql(u8, name, "read")) {
            found_read = true;
            // A concrete implementation names its receiver itself.
            try testing.expectEqual(TypeId.poison, head.?.held);
        } else if (std.mem.eql(u8, name, "first")) {
            found_first = true;
            // A generic one needs the receiver in the key.
            try testing.expectEqual(TypeId.u8, head.?.held);
        } else if (std.mem.eql(u8, name, "plain")) {
            found_plain = true;
            try testing.expect(head == null);
        }
    }
    try testing.expect(found_read and found_first and found_plain);
}

test "simd representation keys retain ordered independent parameter components" {
    const plain: InstanceKey = .{ .body = .{ .declaration = .at(5) }, .args = &.{}, .self_ty = .poison, .representations = &.{ false, false } };
    var left = plain;
    left.representations = &.{ true, false };
    var right = plain;
    right.representations = &.{ false, true };
    var same = plain;
    same.representations = &.{ true, false };
    try testing.expect(!plain.eql(left));
    try testing.expect(!left.eql(right));
    try testing.expect(left.eql(same));
    try testing.expectEqual(left.hash(), same.hash());
    try testing.expect(left.hash() != right.hash());
}

test "simd representation keys distinguish generated symbols before bounded spelling" {
    const gpa = testing.allocator;
    var pool = try Typing.Builder.init(gpa);
    defer pool.deinit();
    var left: [512]bool = @splat(false);
    var right = left;
    left[0] = true;
    right[right.len - 1] = true;
    const a = try symbolForGenerated(gpa, .closure_settle, .{ .type = .u8 }, &.{}, .poison, &.{}, &pool, &left, &.{}, &.{}, null);
    defer gpa.free(a);
    const b = try symbolForGenerated(gpa, .closure_settle, .{ .type = .u8 }, &.{}, .poison, &.{}, &pool, &right, &.{}, &.{}, null);
    defer gpa.free(b);
    const same = try symbolForGenerated(gpa, .closure_settle, .{ .type = .u8 }, &.{}, .poison, &.{}, &pool, &left, &.{}, &.{}, null);
    defer gpa.free(same);
    try testing.expect(!std.mem.eql(u8, a, b));
    try testing.expectEqualStrings(a, same);
}

test "simd projection ancestry bounds deep distinct paths and isolates siblings" {
    var ancestry = ProjectionAncestry.init(testing.allocator);
    defer ancestry.deinit();
    const depth = 4096;
    var root: ProjectionAncestry.Root = .empty;
    var earlier: ProjectionAncestry.Root = .empty;
    for (0..depth) |ordinal| {
        const key: ProjectionAncestry.Key = .{ .ty = @enumFromInt(ordinal + 100), .incoming = .{ .field = @enumFromInt(0) } };
        try testing.expect(ancestry.find(root, key) == null);
        root = try ancestry.extend(root, key, @enumFromInt(ordinal));
        if (ordinal == 31) earlier = root;
    }
    try testing.expect(ancestry.probes <= 64 * depth);
    const repeated: ProjectionAncestry.Key = .{ .ty = @enumFromInt(117), .incoming = .{ .field = @enumFromInt(0) } };
    try testing.expectEqual(@as(?RequestValueId, @enumFromInt(17)), ancestry.find(root, repeated));
    const sibling_key: ProjectionAncestry.Key = .{ .ty = .u8, .incoming = .element };
    const sibling = try ancestry.extend(earlier, sibling_key, @enumFromInt(depth));
    try testing.expect(ancestry.find(root, sibling_key) == null);
    try testing.expectEqual(@as(?RequestValueId, @enumFromInt(depth)), ancestry.find(sibling, sibling_key));
    try testing.expect(ancestry.find(.empty, repeated) == null);
}

test "simd projection ancestry index preserves active path lookup answers" {
    const count = 48;
    const Written = struct { parent: usize, key: ProjectionAncestry.Key, value: RequestValueId };
    var written: [count]Written = undefined;
    var roots: [count + 1]ProjectionAncestry.Root = undefined;
    roots[0] = .empty;
    var ancestry = ProjectionAncestry.init(testing.allocator);
    defer ancestry.deinit();
    for (0..count) |ordinal| {
        const parent = ordinal / 2;
        const key: ProjectionAncestry.Key = .{ .ty = @enumFromInt(100 + ordinal % 5), .incoming = if (ordinal % 3 == 0) .element else .{ .field = @enumFromInt(ordinal % 4) } };
        written[ordinal] = .{ .parent = parent, .key = key, .value = @enumFromInt(ordinal) };
        roots[ordinal + 1] = try ancestry.extend(roots[parent], key, @enumFromInt(ordinal));
        // A test-only linear oracle checks the original nearest-ancestor
        // answer, including overwrite, branch isolation and old roots.
        for (0..ordinal + 2) |root| for (written[0 .. ordinal + 1]) |query| {
            var expected: ?RequestValueId = null;
            var cursor = root;
            while (cursor != 0) {
                const at = written[cursor - 1];
                if (std.meta.eql(at.key, query.key)) {
                    expected = at.value;
                    break;
                }
                cursor = at.parent;
            }
            try testing.expectEqual(expected, ancestry.find(roots[root], query.key));
        };
    }
}

test "simd projection ancestry allocation failures preserve old roots and one owner" {
    try testing.checkAllAllocationFailures(testing.allocator, struct {
        fn exercise(gpa: std.mem.Allocator) !void {
            var ancestry = ProjectionAncestry.init(gpa);
            defer ancestry.deinit();
            var root: ProjectionAncestry.Root = .empty;
            const first: ProjectionAncestry.Key = .{ .ty = .u8, .incoming = .element };
            root = try ancestry.extend(root, first, @enumFromInt(0));
            const before = root;
            for (0..8) |ordinal| {
                const key: ProjectionAncestry.Key = .{ .ty = @enumFromInt(100 + ordinal), .incoming = .{ .field = @enumFromInt(0) } };
                root = ancestry.extend(root, key, @enumFromInt(ordinal + 1)) catch |err| {
                    try testing.expectEqual(@as(?RequestValueId, @enumFromInt(0)), ancestry.find(before, first));
                    try testing.expect(ancestry.find(before, key) == null);
                    return err;
                };
                try testing.expect(ancestry.find(before, key) == null);
            }
            try testing.expectEqual(@as(?RequestValueId, @enumFromInt(0)), ancestry.find(before, first));
            try testing.expectEqual(@as(?RequestValueId, @enumFromInt(0)), ancestry.find(root, first));
        }
    }.exercise, .{});
}

test "simd component walking indexes deep active paths and preserves sibling aliases" {
    const gpa = testing.allocator;
    var values: RequestValues = .{};
    defer values.deinit(gpa);
    const depth = 256;
    for (0..depth + 1) |ordinal| try values.nodes.append(gpa, .{ .ty = .unit, .fact = @enumFromInt(@as(u32, @intCast(ordinal))) });
    for (0..depth) |ordinal| try values.putChild(gpa, @enumFromInt(ordinal), .{ .field = @enumFromInt(@as(u32, @intCast(ordinal))) }, @enumFromInt(@as(u32, @intCast(ordinal + 1))));
    // A regular recursive backreference must stop at the active path only.
    try values.putChild(gpa, @enumFromInt(depth), .{ .field = @enumFromInt(9999) }, @enumFromInt(0));
    var walk = try RequestValues.Walk.init(gpa, &values, @enumFromInt(0));
    defer walk.deinit();
    var seen: usize = 0;
    var leaf_depth: usize = 0;
    while (try walk.next()) |entry| {
        seen += 1;
        if (entry.value.index() == depth) leaf_depth = entry.path.len;
    }
    try testing.expectEqual(@as(usize, depth), seen);
    try testing.expectEqual(@as(usize, depth), leaf_depth);
    // Count actual ancestry probes, not just retained nodes: scanning every
    // ancestor for each child would do depth*(depth+1)/2 comparisons.
    try testing.expectEqual(@as(usize, depth + 1), walk.ancestry_probes);
    try testing.expectEqual(@as(usize, 0), walk.active.count());
    const shared_root: RequestValueId = @enumFromInt(values.nodes.len);
    try values.nodes.append(gpa, .{ .ty = .unit, .fact = @enumFromInt(0) });
    const shared_leaf: RequestValueId = @enumFromInt(values.nodes.len);
    try values.nodes.append(gpa, .{ .ty = .unit, .fact = @enumFromInt(0) });
    try values.putChild(gpa, shared_root, .{ .field = @enumFromInt(1) }, shared_leaf);
    try values.putChild(gpa, shared_root, .{ .field = @enumFromInt(2) }, shared_leaf);
    var siblings = try RequestValues.Walk.init(gpa, &values, shared_root);
    defer siblings.deinit();
    seen = 0;
    while (try siblings.next()) |entry| {
        try testing.expectEqual(@as(usize, 1), entry.path.len);
        seen += 1;
    }
    try testing.expectEqual(@as(usize, 2), seen);
}

test "simd component walking allocation failures keep one path owner" {
    try testing.checkAllAllocationFailures(testing.allocator, componentWalkAllocationFailure, .{});
}

test "simd capture write certainty includes unsupported alias alternatives" {
    const AliasRoutes = @import("../ownership/cfg.zig").AliasRoutes;
    const precise: AliasRoutes.Fact = .{
        .carrier = .root,
        .origin = .{ .root = @enumFromInt(4), .path = .root, .external = false, .temporary = .none, .lent = @enumFromInt(8) },
        .invalid = .none,
        .ambient = false,
        .symbolic = false,
        .exclusions = .empty,
    };
    var single: RequestBody.CaptureCertainty = .{};
    try std.testing.expect(single.consider(precise, true, false));
    try std.testing.expect(single.consider(precise, true, true));
    try std.testing.expect(single.strong(false));
    try std.testing.expect(!single.strong(true));
    var alternatives = [_]AliasRoutes.Fact{precise} ** 7;
    alternatives[0].origin.path = @enumFromInt(1);
    alternatives[1].origin.external = true;
    alternatives[2].ambient = true;
    alternatives[3].symbolic = true;
    alternatives[4].exclusions = @enumFromInt(1);
    alternatives[5].invalid = @enumFromInt(9);
    alternatives[6].origin.root = .none;
    for (alternatives) |alternative| {
        var mixed: RequestBody.CaptureCertainty = .{};
        try std.testing.expect(mixed.consider(precise, true, false));
        try std.testing.expect(!mixed.consider(alternative, true, false));
        try std.testing.expect(!mixed.strong(false));
    }
    var different_loan: RequestBody.CaptureCertainty = .{};
    try std.testing.expect(different_loan.consider(precise, true, false));
    try std.testing.expect(!different_loan.consider(precise, false, true));
    try std.testing.expect(!different_loan.strong(false));
}

test "simd type use patterns preserve ordered nominal arguments and shared array prefixes" {
    const gpa = std.testing.allocator;
    var patterns: RequestPatterns = .{};
    defer patterns.deinit(gpa);
    const requested = try patterns.array(gpa, true, .ordinary);
    try std.testing.expectEqual(RequestPatterns.Id.ordinary, try patterns.array(gpa, false, .ordinary));
    const forward = try patterns.nominal(gpa, @enumFromInt(11), &.{ requested, .ordinary });
    const reverse = try patterns.nominal(gpa, @enumFromInt(11), &.{ .ordinary, requested });
    try std.testing.expect(forward != reverse);
    try std.testing.expectEqual(forward, try patterns.nominal(gpa, @enumFromInt(11), &.{ requested, .ordinary }));
    var prefix = requested;
    for (0..4096) |_| {
        const next = try patterns.array(gpa, false, prefix);
        try std.testing.expectEqual(next, try patterns.array(gpa, false, prefix));
        prefix = next;
    }
    try std.testing.expectEqual(@as(usize, 4099), patterns.nodes.len);
}

test "simd type use pattern allocation failures retain one argument owner" {
    try typeUsePatternAllocationFailure(std.testing.allocator);
    try std.testing.checkAllAllocationFailures(std.testing.allocator, typeUsePatternAllocationFailure, .{});
}

test "simd type use patterns preserve unresolved lexical parameter leaves" {
    const gpa = std.testing.allocator;
    var patterns: RequestPatterns = .{};
    defer patterns.deinit(gpa);
    const first = try patterns.parameter(gpa, .{ .owner = .at(2), .ordinal = 0 });
    const second = try patterns.parameter(gpa, .{ .owner = .at(2), .ordinal = 1 });
    const other_owner = try patterns.parameter(gpa, .{ .owner = .at(3), .ordinal = 0 });
    try std.testing.expect(first != second and first != other_owner);
    try std.testing.expectEqual(first, try patterns.parameter(gpa, .{ .owner = .at(2), .ordinal = 0 }));
    try std.testing.expect(try patterns.array(gpa, false, first) != .ordinary);
    const forward = try patterns.nominal(gpa, .at(4), &.{ first, second });
    const reverse = try patterns.nominal(gpa, .at(4), &.{ second, first });
    try std.testing.expect(forward != reverse);
}

test "simd instance type request signatures retain lexical identity apart from value modes" {
    const first = [_]TypeRequest{.{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &.{} }};
    const second = [_]TypeRequest{.{ .parameter = .{ .owner = .at(2), .ordinal = 1 }, .path = &.{} }};
    const other = [_]TypeRequest{.{ .parameter = .{ .owner = .at(3), .ordinal = 0 }, .path = &.{} }};
    const base: InstanceKey = .{ .body = .{ .declaration = .at(1) }, .args = &.{.u8}, .self_ty = .poison };
    var a = base;
    a.type_requests = &first;
    var b = base;
    b.type_requests = &second;
    var c = base;
    c.type_requests = &other;
    var value = base;
    value.representations = &.{true};
    try std.testing.expect(!a.eql(b) and !a.eql(c) and !a.eql(value));
    try std.testing.expect(a.hash() != b.hash() and a.hash() != c.hash() and a.hash() != value.hash());
    const gpa = std.testing.allocator;
    const copied = try copyTypeRequests(gpa, &first);
    defer freeTypeRequests(gpa, copied);
    try std.testing.expect(typeRequestsEqual(&first, copied));
}

test "simd type request signatures distinguish generated symbols and canonical paths" {
    const gpa = std.testing.allocator;
    var pool = try Typing.Builder.init(gpa);
    defer pool.deinit();
    const root = [_]TypeRequest{.{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &.{} }};
    const child = [_]TypeRequest{.{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &.{.element} }};
    const a = try symbolForGenerated(gpa, .closure_settle, .{ .type = .u8 }, &.{}, .poison, &.{}, &pool, &.{}, &.{}, &root, .{ .own = .at(2) });
    defer gpa.free(a);
    const b = try symbolForGenerated(gpa, .closure_settle, .{ .type = .u8 }, &.{}, .poison, &.{}, &pool, &.{}, &.{}, &child, .{ .own = .at(2) });
    defer gpa.free(b);
    try std.testing.expect(!std.mem.eql(u8, a, b));
    var unordered = [_]TypeRequest{
        .{ .parameter = .{ .owner = .at(3), .ordinal = 0 }, .path = &.{} },
        .{ .parameter = .{ .owner = .at(2), .ordinal = 1 }, .path = &.{} },
        .{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &.{.element} },
        .{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &.{} },
    };
    std.mem.sort(TypeRequest, &unordered, {}, typeRequestLess);
    try std.testing.expectEqual(@as(usize, 0), unordered[0].path.len);
    try std.testing.expectEqual(@as(usize, 1), unordered[1].path.len);
    try std.testing.expectEqual(@as(u32, 1), unordered[2].parameter.ordinal);
    try std.testing.expectEqual(DeclId.at(3), unordered[3].parameter.owner);
}

test "simd type request path allocation failures preserve one owner" {
    try typeRequestPathAllocationFailure(std.testing.allocator);
    try std.testing.checkAllAllocationFailures(std.testing.allocator, typeRequestPathAllocationFailure, .{});
}

test "simd canonical type use schemas close without recursive variable freshening" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "schemas.lin", .text =
        \\struct Node[A, B] { value: A, next: borrow Node[B, @simd [UInt8; 2]] }
        \\struct Swap[A, B] { first: A, second: B, next: borrow Swap[B, A] }
        \\fn inspect(_node: borrow Node[[UInt8; 2], [UInt8; 2]], _swap: borrow Swap[UInt8, UInt16]) -> UInt8 { 0 }
        \\fn main() -> UInt8 { let _consumer = inspect; 0 }
    };
    var names: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &names);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
    var typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
    var disposals = try @import("../ownership/check.zig").checkTree(gpa, &resolved, &typing, &sink);
    defer disposals.deinit(gpa);
    if (sink.hasErrors()) for (sink.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!sink.hasErrors());
    var out = try instantiate(gpa, &resolved.expanded, &resolved.resolution, &typing, &disposals, &sink, .program);
    defer out.deinit();
    var flow: RequestFlow = .{ .gpa = gpa, .program = &resolved.expanded, .resolution = &resolved.resolution, .typing = &typing, .disposals = &disposals, .sink = &sink, .out = &out };
    defer flow.deinit();
    const tree = &resolved.expanded.ast;
    var node_decl: DeclId = .none;
    var swap_decl: DeclId = .none;
    var inspect_decl: DeclId = .none;
    for (0..tree.declCount()) |ordinal| {
        const declaration = DeclId.at(@intCast(ordinal));
        const name = tree.tokenText(tree.declName(declaration));
        if (std.mem.eql(u8, name, "Node")) node_decl = declaration;
        if (std.mem.eql(u8, name, "Swap")) swap_decl = declaration;
        if (std.mem.eql(u8, name, "inspect")) inspect_decl = declaration;
    }
    try testing.expect(node_decl != .none and swap_decl != .none and inspect_decl != .none);
    var inspect_context: ?InstanceId = null;
    for (out.builder.instances.items, 0..) |instance, ordinal| {
        if (instance.key.body == .declaration and instance.key.body.declaration == inspect_decl) {
            inspect_context = @enumFromInt(ordinal);
            break;
        }
    }
    try testing.expect(inspect_context != null);
    const node_fields = tree.declFields(node_decl);
    var concrete = try flow.type_uses.read(&flow, tree.declParams(inspect_decl)[0].written, inspect_decl, .ordinary, inspect_context.?);
    var stable: RequestPatterns.Id = .ordinary;
    for (0..8) |step| {
        const value = try flow.type_uses.read(&flow, node_fields[0].written, node_decl, concrete, inspect_context.?);
        const requested = value != .ordinary and flow.type_uses.patterns.nodes.items(.kind)[@intFromEnum(value) - 1] == .array and flow.type_uses.patterns.nodes.items(.requested)[@intFromEnum(value) - 1];
        try testing.expectEqual(step >= 2, requested);
        const next = try flow.type_uses.read(&flow, node_fields[1].written, node_decl, concrete, inspect_context.?);
        if (step >= 2) try testing.expectEqual(concrete, next);
        concrete = next;
        stable = concrete;
    }
    const swap_fields = tree.declFields(swap_decl);
    const first = try flow.type_uses.read(&flow, swap_fields[0].written, swap_decl, .ordinary, inspect_context.?);
    const second = try flow.type_uses.read(&flow, swap_fields[1].written, swap_decl, .ordinary, inspect_context.?);
    try testing.expect(first != second);
    const forward = try flow.type_uses.patterns.nominal(gpa, swap_decl, &.{ first, second });
    const reverse = try flow.type_uses.read(&flow, swap_fields[2].written, swap_decl, forward, inspect_context.?);
    try testing.expect(reverse != forward);
    try testing.expectEqual(forward, try flow.type_uses.read(&flow, swap_fields[2].written, swap_decl, reverse, inspect_context.?));
    const pattern_count = flow.type_uses.patterns.nodes.len;
    const normalized_count = flow.type_uses.normalized.count();
    const variables = flow.type_uses.patterns.parameters.count();
    try testing.expectEqual(@as(u32, 2), variables);
    // All three lookups are warm. Even a caller with no scratch space left can reuse them.
    var failing = testing.FailingAllocator.init(gpa, .{ .fail_index = 0 });
    flow.gpa = failing.allocator();
    defer flow.gpa = gpa;
    for (0..4096) |_| {
        try testing.expectEqual(stable, try flow.type_uses.read(&flow, node_fields[1].written, node_decl, stable, inspect_context.?));
        try testing.expectEqual(reverse, try flow.type_uses.read(&flow, swap_fields[2].written, swap_decl, forward, inspect_context.?));
        try testing.expectEqual(forward, try flow.type_uses.read(&flow, swap_fields[2].written, swap_decl, reverse, inspect_context.?));
    }
    try testing.expectEqual(pattern_count, flow.type_uses.patterns.nodes.len);
    try testing.expectEqual(normalized_count, flow.type_uses.normalized.count());
    try testing.expectEqual(variables, flow.type_uses.patterns.parameters.count());
}

test "simd implementation origin type argument projection hashes retain every ordinal" {
    const gpa = std.testing.allocator;
    var type_hashes: std.AutoHashMapUnmanaged(u64, void) = .empty;
    defer type_hashes.deinit(gpa);
    var value_hashes: std.AutoHashMapUnmanaged(u64, void) = .empty;
    defer value_hashes.deinit(gpa);
    for (0..64) |ordinal| {
        const path = [_]ComponentProjection{.{ .type_argument = @intCast(ordinal) }};
        const types = [_]TypeRequest{.{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &path }};
        const values = [_]ComponentRequest{.{ .parameter = 0, .path = &path }};
        const base: InstanceKey = .{ .body = .{ .declaration = .at(1) }, .args = &.{.u8}, .self_ty = .poison };
        var type_key = base;
        type_key.type_requests = &types;
        var value_key = base;
        value_key.component_requests = &values;
        // Positional port families must not deterministically collapse into
        // one collision chain despite their distinct equality keys.
        try std.testing.expect(!(try type_hashes.getOrPut(gpa, type_key.hash())).found_existing);
        try std.testing.expect(!(try value_hashes.getOrPut(gpa, value_key.hash())).found_existing);
    }
}

test "simd implementation origin queries build each selected template once" {
    try implementationOriginCacheOwnership(std.testing.allocator);
}

test "simd implementation origin cache allocation failures release every template" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, implementationOriginCacheOwnership, .{});
}

test "simd closed behavior publication allocation failures preserve key and fact owners" {
    var syntax = std.heap.ArenaAllocator.init(testing.allocator);
    defer syntax.deinit();
    const arena = syntax.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "publication.lin", .text =
        \\struct Holder { values: [UInt8; 2] }
        \\fn ignore(_holder: Holder) -> UInt8 { 0 }
        \\fn main() -> UInt8 { ignore(Holder { values = [1, 2] }) }
    };
    var names: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(arena);
    const tokens = try @import("../lexer/lexer.zig").tokenize(arena, &source, .from(0), &sink, &names);
    var ast = try @import("../parser/parser.zig").parse(arena, &source, .from(0), tokens, &sink);
    var resolved = try @import("resolve.zig").resolveTree(arena, &ast, &sink);
    var typing = try typecheck.typecheckTree(arena, &resolved, &sink);
    var disposals = try @import("../ownership/check.zig").checkTree(arena, &resolved, &typing, &sink);
    defer disposals.deinit(arena);
    try testing.expect(!sink.hasErrors());
    const Fixture = struct {
        fn run(res: @TypeOf(&resolved), checked: *const Typing, plan: *const DisposalPlan, diagnostics: *Sink, failure: usize) !bool {
            // Preparation and publication share one allocator owner. Only
            // publication allocations fail; freeing pre-existing keys remains
            // charged to the same owner, including on the successful transfer.
            var failing = testing.FailingAllocator.init(testing.allocator, .{ .resize_fail_index = 0 });
            const gpa = failing.allocator();
            const complete = block: {
                var out = try instantiate(gpa, &res.expanded, &res.resolution, checked, plan, diagnostics, .program);
                defer out.deinit();
                try testing.expect(!diagnostics.hasErrors());
                const original = out.builder.instances.items.len;
                try testing.expectEqual(@as(usize, 2), original);
                var base: InstanceId = .none;
                var main_id: InstanceId = .none;
                for (out.builder.instances.items, 0..) |instance, ordinal| {
                    if (instance.key.body != .declaration) continue;
                    const declaration = instance.key.body.declaration;
                    if (declaration == res.resolution.entry) main_id = .at(@intCast(ordinal));
                    if (std.mem.eql(u8, res.expanded.ast.tokenText(res.expanded.ast.declName(declaration)), "ignore")) base = .at(@intCast(ordinal));
                }
                try testing.expect(base != .none and main_id != .none);
                const path = [_]ComponentProjection{.{ .field = @enumFromInt(0) }};
                const components = [_]ComponentRequest{.{ .parameter = 0, .path = &path }};
                var key = out.builder.instances.items[base.index()].key;
                key.component_requests = &components;
                const duplicate = try out.builder.intern(key, &res.expanded, &out.pool);
                try testing.expect(duplicate.fresh);
                // A valid but unobserved incoming Holder.values request has
                // the same closed ignore body. Clone its owned retained rows
                // to exercise compaction without reparsing the library on
                // every allocator failure.
                const before = out.builder.representation_facts.get(base).?;
                const after = try RepresentationFacts.insert(gpa, &out.builder.representation_facts, duplicate.id);
                after.expressions = try before.expressions.clone(gpa);
                after.placed_expressions = try before.placed_expressions.clone(gpa);
                after.calls = try before.calls.clone(gpa);
                after.placed_calls = try before.placed_calls.clone(gpa);
                after.type_parameters = try before.type_parameters.clone(gpa);
                after.writebacks = try before.writebacks.clone(gpa);
                try after.parameters.appendSlice(gpa, before.parameters.items);
                try after.results.appendSlice(gpa, before.results.items);
                after.state = before.state;
                var callers = out.builder.representation_facts.get(main_id).?.calls.valueIterator();
                const target = callers.next().?;
                try testing.expect(callers.next() == null);
                target.* = duplicate.id;
                try testing.expectEqual(@as(usize, 0), out.builder.reference_targets.items.len);
                for (0..out.builder.instances.items.len) |_| try out.builder.reference_ranges.append(gpa, .{ .start = 0, .end = 0 });
                const canonical = try gpa.alloc(InstanceId, out.builder.instances.items.len);
                defer gpa.free(canonical);
                for (canonical, 0..) |*id, ordinal| id.* = .at(@intCast(ordinal));
                canonical[duplicate.id.index()] = base;
                var flow: RequestFlow = .{ .gpa = gpa, .program = &res.expanded, .resolution = &res.resolution, .typing = checked, .disposals = plan, .sink = diagnostics, .out = &out };
                defer flow.deinit();
                failing.fail_index = failing.alloc_index + failure;
                RequestFlow.publish(flow.gpa, &flow.out.builder, canonical, &flow.logical_origins) catch |err| {
                    try testing.expectEqual(error.OutOfMemory, err);
                    try testing.expect(failing.has_induced_failure);
                    try testing.expectEqual(original + 1, out.builder.instances.items.len);
                    try testing.expect(out.builder.instances.items[duplicate.id.index()].key.eql(key));
                    var unchanged = out.builder.representation_facts.get(main_id).?.calls.valueIterator();
                    try testing.expectEqual(duplicate.id, unchanged.next().?.*);
                    break :block false;
                };
                try testing.expect(!failing.has_induced_failure);
                try testing.expectEqual(original, out.builder.instances.items.len);
                var mapped = out.builder.representation_facts.get(main_id).?.calls.valueIterator();
                try testing.expectEqual(base, mapped.next().?.*);
                break :block true;
            };
            try testing.expectEqual(failing.allocated_bytes, failing.freed_bytes);
            return complete;
        }
    };
    var failure: usize = 0;
    while (!try Fixture.run(&resolved, &typing, &disposals, &sink, failure)) : (failure += 1) {}
    try testing.expect(failure != 0);
}

test "simd associated admission ports retain identity and reuse parent environments" {
    try associatedAdmissionOwnership(std.testing.allocator);
}

test "simd associated admission ports release owned joins and maps on allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, associatedAdmissionOwnership, .{});
}

test "simd associated logical scopes keep lexical owners positions and Self flat" {
    try associatedLogicalScopeOwnership(std.testing.allocator);
}

test "simd associated logical scope allocation failures release both owned argument runs" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, associatedLogicalScopeOwnership, .{});
}

test "simd request symbols distinguish own enclosing and provided owners" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "symbol-owners.lin", .text =
        \\trait Scale[phantom T] {
        \\    fn provided[U](sink input: U) -> U { input }
        \\}
        \\impl Scale[UInt8] for UInt16 {}
        \\struct Cell[T] { value: T }
        \\impl[T] Cell[T] {
        \\    fn member[U](_self: Self, sink input: U) -> U where carries(input) { input }
        \\}
        \\fn _outer[V](_input: V) {
        \\    let run = || UInt8(0)
        \\    let _answer = run()
        \\}
        \\fn main() -> UInt8 {
        \\    let cell: Cell[UInt8] = .{ value = 1 }
        \\    let _answer = cell.member[UInt16](2)
        \\    0
        \\}
    };
    var interner: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    const resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
    var typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
    try testing.expect(!sink.hasErrors());
    const tree = &resolved.expanded.ast;
    var member: DeclId = .none;
    var provided: DeclId = .none;
    var outer: DeclId = .none;
    for (0..tree.declCount()) |ordinal| {
        const declaration = DeclId.at(@intCast(ordinal));
        const name = tree.tokenText(tree.declName(declaration));
        if (std.mem.eql(u8, name, "member")) member = declaration;
        if (std.mem.eql(u8, name, "provided")) provided = declaration;
        if (std.mem.eql(u8, name, "_outer")) outer = declaration;
    }
    try testing.expect(member != .none and provided != .none and outer != .none);
    var names: TypeRequestOwnerNames = .{ .program = &resolved.expanded, .resolution = &resolved.resolution };
    defer names.deinit(gpa);
    var pool = try Typing.Builder.reopen(gpa, &typing);
    defer pool.deinit();
    const scopes = [_]TypeRequestSymbolScope{
        names.scope(.{ .declaration = member }, &pool),
        names.scope(.{ .declaration = provided }, &pool),
    };
    var texts: [4][]const u8 = undefined;
    for (scopes, 0..) |scope, ordinal| {
        try testing.expect(scope.own != scope.enclosing and scope.enclosing != .none);
        for ([_]DeclId{ scope.own, scope.enclosing }, 0..) |owner, kind| {
            const requests = [_]TypeRequest{.{ .parameter = .{ .owner = owner, .ordinal = 0 }, .path = &.{} }};
            var out: std.ArrayList(u8) = .empty;
            try appendTypeRequests(gpa, &out, &requests, scope);
            texts[ordinal * 2 + kind] = out.items;
        }
    }
    try testing.expectEqualStrings("!types[3:own:0;]", texts[0]);
    try testing.expectEqualStrings("!types[4:impl:0;]", texts[1]);
    try testing.expectEqualStrings("!types[3:own:0;]", texts[2]);
    try testing.expectEqualStrings("!types[5:trait:0;]", texts[3]);
    const own_request = [_]TypeRequest{.{ .parameter = .{ .owner = member, .ordinal = 0 }, .path = &.{} }};
    const impl_request = [_]TypeRequest{.{ .parameter = .{ .owner = scopes[0].enclosing, .ordinal = 0 }, .path = &.{} }};
    const implementation = typing.implementationOf(member).?;
    const self_ty = try pool.substitute(implementation.ty, implementation.decl.index(), &.{.u16});
    const own_symbol = try symbolFor(gpa, tree, &resolved.expanded, member, &.{.u8}, &pool, self_ty, &.{.u16}, &.{}, &.{}, &own_request, scopes[0]);
    const impl_symbol = try symbolFor(gpa, tree, &resolved.expanded, member, &.{.u8}, &pool, self_ty, &.{.u16}, &.{}, &.{}, &impl_request, scopes[0]);
    try testing.expect(!std.mem.eql(u8, own_symbol, impl_symbol));
    const provided_own = [_]TypeRequest{.{ .parameter = .{ .owner = provided, .ordinal = 0 }, .path = &.{} }};
    const provided_trait = [_]TypeRequest{.{ .parameter = .{ .owner = scopes[1].enclosing, .ordinal = 0 }, .path = &.{} }};
    const provided_symbol = try symbolFor(gpa, tree, &resolved.expanded, provided, &.{.u8}, &pool, .u16, &.{.u8}, &.{}, &.{}, &provided_own, scopes[1]);
    const trait_symbol = try symbolFor(gpa, tree, &resolved.expanded, provided, &.{.u8}, &pool, .u16, &.{.u8}, &.{}, &.{}, &provided_trait, scopes[1]);
    try testing.expect(!std.mem.eql(u8, provided_symbol, trait_symbol));
    try testing.expect(typing.closures.len > 0);
    var found = false;
    for (typing.closures, 0..) |descriptor, ordinal| {
        if (descriptor.enclosing != outer) continue;
        const scope = names.scope(.{ .closure = .at(@intCast(ordinal)) }, &pool);
        try testing.expectEqual(outer, scope.own);
        const requests = [_]TypeRequest{.{ .parameter = .{ .owner = outer, .ordinal = 0 }, .path = &.{} }};
        var out: std.ArrayList(u8) = .empty;
        try appendTypeRequests(gpa, &out, &requests, scope);
        try testing.expectEqualStrings("!types[3:own:0;]", out.items);
        const closure_symbol = try symbolForGenerated(gpa, .lambda, .{ .closure = .at(@intCast(ordinal)) }, &.{.u8}, .poison, &.{}, &pool, &.{}, &.{}, &requests, scope);
        const enclosing_symbol = try symbolFor(gpa, tree, &resolved.expanded, outer, &.{.u8}, &pool, .poison, &.{}, &.{}, &.{}, &requests, scope);
        try testing.expect(!std.mem.eql(u8, closure_symbol, enclosing_symbol));
        found = true;
    }
    try testing.expect(found);
}

test "simd request symbol declaration identities own cache and output through failures" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "source-owner-names.lin", .text =
        \\fn _alpha[T](sink value: T) -> T { value }
        \\fn _beta[T](sink value: T) -> T { value }
        \\fn main() -> UInt8 { 0 }
    };
    var interner: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &sink);
    const resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &sink);
    const typing = try typecheck.typecheckTree(gpa, &resolved, &sink);
    try testing.expect(!sink.hasErrors());
    var declarations: [3]DeclId = .{ .none, .none, .none };
    const tree = &resolved.expanded.ast;
    for (0..tree.declCount()) |ordinal| {
        const d = DeclId.at(@intCast(ordinal));
        const name = tree.tokenText(tree.declName(d));
        if (std.mem.eql(u8, name, "main")) declarations[0] = d;
        if (std.mem.eql(u8, name, "_alpha")) declarations[1] = d;
        if (std.mem.eql(u8, name, "_beta")) declarations[2] = d;
    }
    for (declarations) |d| try testing.expect(d != .none);
    try requestOwnerNameOwnership(testing.allocator, &resolved.expanded, &resolved.resolution, &typing, declarations[0], declarations[1], declarations[2]);
    try testing.checkAllAllocationFailures(testing.allocator, requestOwnerNameOwnership, .{ &resolved.expanded, &resolved.resolution, &typing, declarations[0], declarations[1], declarations[2] });
}

test "simd selected callee batches ignore hash layout and prefix source IDs" {
    const gpa = testing.allocator;
    const instances = [_]Instance{
        .{ .key = .{ .body = .{ .declaration = .at(0) }, .args = &.{}, .self_ty = .poison }, .name = "zeta" },
        .{ .key = .{ .body = .{ .declaration = .at(1) }, .args = &.{}, .self_ty = .poison }, .name = "beta" },
        .{ .key = .{ .body = .{ .declaration = .at(2) }, .args = &.{}, .self_ty = .poison }, .name = "alpha" },
        .{ .key = .{ .body = .{ .declaration = .at(3) }, .args = &.{}, .self_ty = .poison }, .name = "mu" },
    };
    for ([_]u32{ 0, 3000 }) |offset| for ([_]bool{ false, true }) |reverse| {
        var facts: RepresentationFacts.Facts = .{};
        defer facts.deinit(gpa);
        for (0..2) |step| {
            const ordinal: u32 = @intCast(if (reverse) 1 - step else step);
            try facts.calls.put(gpa, ExprId.at(offset + ordinal + 1), InstanceId.at(ordinal));
            try facts.placed_calls.put(gpa, .{ .expression = .at(offset + ordinal + 3), .placement = .{ .schedule = .at(offset + 9), .exit = .at(offset + ordinal + 10) } }, InstanceId.at(ordinal + 2));
        }
        var pending: std.ArrayList(InstanceId) = .empty;
        defer pending.deinit(gpa);
        try pending.append(gpa, .at(3));
        const queued_from = pending.items.len;
        var calls = facts.calls.valueIterator();
        while (calls.next()) |callee| try pending.append(gpa, callee.*);
        var placed = facts.placed_calls.valueIterator();
        while (placed.next()) |callee| try pending.append(gpa, callee.*);
        sortPendingInstances(&instances, pending.items[queued_from..]);
        try testing.expectEqual(InstanceId.at(3), pending.items[0]);
        try testing.expectEqualSlices(InstanceId, &.{ .at(2), .at(1), .at(3), .at(0) }, pending.items[queued_from..]);
    };
}

test "simd kept body physical transfers preserve distinct computations and release allocations" {
    try testing.checkAllAllocationFailures(testing.allocator, requestPhysicalValueOwnership, .{});
}

test "simd kept body physical transfer queries have indexed deep work" {
    const gpa = testing.allocator;
    const depth = 4096;
    var graph: RequestViewGraph = .{};
    defer graph.deinit(gpa);
    _ = try graph.register(gpa, @enumFromInt(0), @enumFromInt(0), .poison);
    graph.input(@enumFromInt(0), 0);
    for (1..depth + 1) |index| {
        _ = try graph.register(gpa, @enumFromInt(index), @enumFromInt(0), .poison);
        try graph.forward(gpa, @enumFromInt(index - 1), @enumFromInt(index));
    }
    graph.freeze();
    var values: RequestPhysicalValues = .{ .gpa = gpa, .graph = &graph };
    defer values.deinit();
    const root: RequestPhysicalValues.Query = .{ .view = @enumFromInt(0) };
    try testing.expectEqual(root, (try values.resolve(.{ .view = @enumFromInt(depth) })).?);
    for (0..depth + 1) |index|
        try testing.expectEqual(root, (try values.resolve(.{ .view = @enumFromInt(index) })).?);
    try testing.expectEqual(@as(usize, depth + 1), values.work.questions);
    try testing.expectEqual(@as(usize, depth), values.work.edges);
}

test "simd callable source patterns preserve result position and release every allocation" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, callableSourcePatternOwnership, .{});
}

test "simd generated erased entry equations retain lexical ports and release allocations" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const setup = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "entry.lin", .text =
        \\struct Tag[phantom T] {}
        \\fn outer[T](_tag: Tag[T]) -> UInt8 {
        \\ let body = |value: [UInt8; 2]| { let _typed: Tag[T] = .{}; value[0] }
        \\ body([1, 2])
        \\}
        \\fn main() -> UInt8 { outer[[UInt8; 2]](.{}) }
    };
    var names: @import("../support/interner.zig").Interner = .empty;
    var diagnostics = Sink.init(setup);
    const tokens = try @import("../lexer/lexer.zig").tokenize(setup, &source, .from(0), &diagnostics, &names);
    var ast = try @import("../parser/parser.zig").parse(setup, &source, .from(0), tokens, &diagnostics);
    var resolved = try @import("resolve.zig").resolveTree(setup, &ast, &diagnostics);
    var typing = try typecheck.typecheckTree(setup, &resolved, &diagnostics);
    var disposals = try @import("../ownership/check.zig").checkTree(setup, &resolved, &typing, &diagnostics);
    defer disposals.deinit(setup);
    if (diagnostics.hasErrors()) for (diagnostics.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!diagnostics.hasErrors());
    var prepared = try instantiate(setup, &resolved.expanded, &resolved.resolution, &typing, &disposals, &diagnostics, .program);
    defer prepared.deinit();
    const concrete = prepared.pool.view();
    var selected: ?TypeId = null;
    for (concrete.pool, 0..) |item, ordinal| {
        if (item != .closure or item.closure.environment != .unit or item.closure.arg_count != 1 or item.closure.body_signature == .poison) continue;
        const argument = concrete.closureArgs(item.closure)[0];
        if (concrete.get(argument) != .array or concrete.get(argument).array.element != .u8) continue;
        try testing.expect(selected == null);
        selected = TypeId.at(@intCast(ordinal));
    }
    try testing.expect(selected != null);
    const Probe = struct {
        fn run(gpa: std.mem.Allocator, program: *const ExpandedProgram, resolution: *const Resolution, checked: *const Typing, plan: *const DisposalPlan, sink: *Sink, callable: TypeId, attempts: *usize) !void {
            attempts.* += 1;
            var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.reopen(gpa, checked) };
            defer out.deinit();
            // This probe enters the full request producer directly, after the
            // optional-graph policy decision normal discovery makes.
            out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
            const closure = out.pool.get(callable).closure;
            const target = try out.builder.intern(closureKey(&out.pool, closure), program, &out.pool);
            const entry = try out.builder.intern(.{ .body = .{ .erased_entry = .{ .callable = callable, .signature = closure.body_signature } }, .args = &.{}, .self_ty = .poison }, program, &out.pool);
            // Discovery initializes each logical body's facts before the
            // request producer runs. Reuse that exact insertion routine.
            _ = try RepresentationFacts.insert(gpa, &out.builder.representation_facts, target.id);
            _ = try RepresentationFacts.insert(gpa, &out.builder.representation_facts, entry.id);
            var flow: RequestFlow = .{ .gpa = gpa, .program = program, .resolution = resolution, .typing = checked, .disposals = plan, .sink = sink, .out = &out };
            defer flow.deinit();
            try testing.expect(try RequestBody.buildErasedEntry(&flow, entry.id));
            const facts = out.builder.representation_facts.get(entry.id).?;
            try testing.expectEqual(@as(usize, 1), facts.parameters.items.len);
            try testing.expectEqual(@as(usize, 2), facts.type_parameters.count());
            try testing.expectEqual(@as(usize, 1), facts.results.items.len);
            try testing.expectEqual(@as(usize, 1), flow.calls.items.len);
            const call = flow.calls.items[0];
            try testing.expect(call.site == .generated and call.site.generated == .erased_closure);
            try testing.expect(call.sourceExpression() == null and call.placement == null);
            try testing.expectEqual(target.id, call.logical);
            try testing.expectEqual(@as(usize, 1), call.arguments.len);
            try testing.expectEqual(@as(usize, 2), flow.type_demands.items.len);
            // Compiler metadata never appends an authored source-view recipe.
            try testing.expectEqual(@as(usize, 0), flow.views.nodes.len);
            try testing.expect(!sink.hasErrors());
            var duplicate_key = closureKey(&out.pool, closure);
            duplicate_key.representations = &.{true};
            const duplicate = try out.builder.intern(duplicate_key, program, &out.pool);
            _ = try RepresentationFacts.insert(gpa, &out.builder.representation_facts, duplicate.id);
            facts.erased_callable = duplicate.id;
            try out.builder.roots.put(gpa, entry.id, {});
            for (out.builder.instances.items) |_| try out.builder.reference_ranges.append(gpa, .{ .start = 0, .end = 0 });
            const canonical = try gpa.alloc(InstanceId, out.builder.instances.items.len);
            defer gpa.free(canonical);
            for (canonical, 0..) |*id, ordinal| id.* = .at(@intCast(ordinal));
            canonical[duplicate.id.index()] = target.id;
            RequestFlow.publish(flow.gpa, &flow.out.builder, canonical, &flow.logical_origins) catch |err| {
                // Publication is transactional even for compiler-generated
                // edges, whose caller has no source expression identity.
                try testing.expectEqual(duplicate.id, facts.erased_callable.?);
                return err;
            };
            try testing.expectEqual(@as(usize, 2), out.builder.instances.items.len);
            var published_roots = out.builder.roots.keyIterator();
            const published_owner = published_roots.next().?.*;
            const published_entry = out.builder.representation_facts.get(published_owner).?;
            const published_target = out.table().lookupClosure(&out.pool, closure).?;
            try testing.expectEqual(published_target, published_entry.erased_callable.?);
            try testing.expect(published_target != duplicate.id);
            try testing.expect(out.builder.instances.items[published_owner.index()].key.body == .erased_entry);
            try testing.expect(out.builder.instances.items[published_target.index()].key.body == .closure);
        }
    };
    var attempts: usize = 0;
    try testing.checkAllAllocationFailures(testing.allocator, Probe.run, .{ &resolved.expanded, &resolved.resolution, &concrete, &disposals, &diagnostics, selected.?, &attempts });
    try testing.expect(attempts > 1);
    std.debug.print("generated entry failure positions checked: {d}\n", .{attempts - 1});
}

test "simd closed erased entry behaviors include generated call successors" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const setup = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "entry.lin", .text =
        \\struct Tag[phantom T] {}
        \\fn outer[T](_tag: Tag[T]) -> UInt8 {
        \\ let body = |value: [UInt8; 2]| { let _typed: Tag[T] = .{}; value[0] }
        \\ body([1, 2])
        \\}
        \\fn main() -> UInt8 { outer[[UInt8; 2]](.{}) }
    };
    var names: @import("../support/interner.zig").Interner = .empty;
    var diagnostics = Sink.init(setup);
    const tokens = try @import("../lexer/lexer.zig").tokenize(setup, &source, .from(0), &diagnostics, &names);
    var ast = try @import("../parser/parser.zig").parse(setup, &source, .from(0), tokens, &diagnostics);
    var resolved = try @import("resolve.zig").resolveTree(setup, &ast, &diagnostics);
    var typing = try typecheck.typecheckTree(setup, &resolved, &diagnostics);
    var disposals = try @import("../ownership/check.zig").checkTree(setup, &resolved, &typing, &diagnostics);
    defer disposals.deinit(setup);
    if (diagnostics.hasErrors()) for (diagnostics.items()) |diagnostic| std.debug.print("{s}\n", .{diagnostic.message});
    try testing.expect(!diagnostics.hasErrors());
    var prepared = try instantiate(setup, &resolved.expanded, &resolved.resolution, &typing, &disposals, &diagnostics, .program);
    defer prepared.deinit();
    const concrete = prepared.pool.view();
    var selected: ?TypeId = null;
    for (concrete.pool, 0..) |item, ordinal| {
        if (item != .closure or item.closure.environment != .unit or item.closure.arg_count != 1 or item.closure.body_signature == .poison) continue;
        const argument = concrete.closureArgs(item.closure)[0];
        if (concrete.get(argument) != .array or concrete.get(argument).array.element != .u8) continue;
        try testing.expect(selected == null);
        selected = TypeId.at(@intCast(ordinal));
    }
    try testing.expect(selected != null);
    const gpa = testing.allocator;
    var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.reopen(gpa, &concrete) };
    defer out.deinit();
    const closure = out.pool.get(selected.?).closure;
    const target = try out.builder.intern(closureKey(&out.pool, closure), &resolved.expanded, &out.pool);
    var requested_key = closureKey(&out.pool, closure);
    requested_key.representations = &.{true};
    const requested = try out.builder.intern(requested_key, &resolved.expanded, &out.pool);
    const entry_key: InstanceKey = .{ .body = .{ .erased_entry = .{ .callable = selected.?, .signature = closure.body_signature } }, .args = &.{}, .self_ty = .poison };
    const first = try out.builder.intern(entry_key, &resolved.expanded, &out.pool);
    var other_key = entry_key;
    // Same logical body and ABI, different context IDs. The quotient clears
    // profiles only after comparing the complete closed successor behavior.
    _ = try out.builder.request_profiles.add(gpa, .unit, .ordinary);
    const parameter = out.pool.callableParams(out.pool.get(closure.body_signature).callable)[0].ty;
    const unknown = try out.builder.request_profiles.add(gpa, parameter, .unknown);
    other_key.input_profiles = &.{unknown};
    const second = try out.builder.intern(other_key, &resolved.expanded, &out.pool);
    for (out.builder.instances.items, 0..) |_, ordinal| {
        _ = try RepresentationFacts.insert(gpa, &out.builder.representation_facts, .at(@intCast(ordinal)));
        try out.builder.reference_ranges.append(gpa, .{ .start = 0, .end = 0 });
    }
    out.builder.representation_facts.get(first.id).?.erased_callable = target.id;
    out.builder.representation_facts.get(second.id).?.erased_callable = requested.id;
    var flow: RequestFlow = .{ .gpa = gpa, .program = &resolved.expanded, .resolution = &resolved.resolution, .typing = &concrete, .disposals = &disposals, .sink = &diagnostics, .out = &out };
    defer flow.deinit();
    try flow.logical_origins.put(gpa, requested.id, target.id);
    try flow.logical_origins.put(gpa, second.id, first.id);
    var summaries = RequestSummaries.init(&flow);
    defer summaries.deinit();
    for (out.builder.instances.items, 0..) |_, ordinal| try summaries.behavior_labels.put(gpa, .at(@intCast(ordinal)), &.{});
    const distinct = try summaries.closedBehaviors();
    defer gpa.free(distinct);
    try testing.expect(distinct[first.id.index()] != distinct[second.id.index()]);
    out.builder.representation_facts.get(second.id).?.erased_callable = target.id;
    const same = try summaries.closedBehaviors();
    defer gpa.free(same);
    try testing.expectEqual(same[first.id.index()], same[second.id.index()]);
}

fn publishProfileVariants(gpa: std.mem.Allocator, extra_profiles: usize) !void {
    var builder = TableBuilder.init(gpa);
    defer builder.deinit();
    for (0..extra_profiles) |_| _ = try builder.request_profiles.add(gpa, .unit, .ordinary);
    const ids = [_]InstanceId{ .at(0), .at(1), .at(2) };
    for (ids) |id| {
        const inputs: []const RequestProfileId = if (id.index() == 0) &.{} else input: {
            const profile = try builder.request_profiles.add(gpa, .u8, .unknown);
            break :input try gpa.dupe(RequestProfileId, &.{profile});
        };
        {
            errdefer gpa.free(inputs);
            const name = try gpa.dupe(u8, ";worker");
            errdefer gpa.free(name);
            try builder.instances.append(gpa, .{
                .key = .{ .body = .{ .declaration = .at(0) }, .args = &.{}, .self_ty = .poison, .input_profiles = inputs },
                .name = name,
            });
        }
        _ = try RepresentationFacts.insert(gpa, &builder.representation_facts, id);
        try builder.reference_ranges.append(gpa, .{ .start = 0, .end = 0 });
        try builder.roots.put(gpa, id, {});
    }
    try RequestFlow.publish(gpa, &builder, &ids, null);
    try testing.expectEqualStrings(";worker", builder.instances.items[0].name);
    try testing.expectEqualStrings(";worker$21profiles[0]", builder.instances.items[1].name);
    try testing.expectEqualStrings(";worker$21profiles[1]", builder.instances.items[2].name);
}

test "simd published profile variants have stable distinct names" {
    try publishProfileVariants(testing.allocator, 1);
    try testing.checkAllAllocationFailures(testing.allocator, publishProfileVariants, .{7});
}

test "simd creator result keys and call scoped inputs preserve independent namespaces" {
    const gpa = testing.allocator;
    const root_request = [_]CreatorResultRequest{.{ .path = &.{} }};
    const nested_path = [_]ComponentProjection{.{ .field = @enumFromInt(0) }};
    const nested_request = [_]CreatorResultRequest{.{ .path = &nested_path }};
    const plain: InstanceKey = .{ .body = .{ .declaration = .at(4) }, .args = &.{}, .self_ty = .poison };
    var requested = plain;
    requested.creator_results = &root_request;
    var nested = plain;
    nested.creator_results = &nested_request;
    try testing.expect(!plain.eql(requested));
    try testing.expect(!requested.eql(nested));
    try testing.expect(plain.hash() != requested.hash());
    try testing.expect(requested.hash() != nested.hash());
    const copied = try copyRequestPaths(CreatorResultRequest, gpa, &nested_request);
    defer freeRequestPaths(gpa, copied);
    var same = plain;
    same.creator_results = copied;
    try testing.expect(nested.eql(same));
    try testing.expectEqual(nested.hash(), same.hash());
    var root_name: std.ArrayList(u8) = .empty;
    defer root_name.deinit(gpa);
    var nested_name: std.ArrayList(u8) = .empty;
    defer nested_name.deinit(gpa);
    try appendCreatorResults(gpa, &root_name, &root_request);
    try appendCreatorResults(gpa, &nested_name, &nested_request);
    try testing.expect(!std.mem.eql(u8, root_name.items, nested_name.items));
    var patterns: RequestPatterns = .{};
    defer patterns.deinit(gpa);
    const original: RequestFlow.CallTypeInputKey = .{ .caller = .at(1), .logical = .at(2), .expression = .at(3), .placement = null, .parameter = .{ .owner = .at(4), .ordinal = 0 } };
    const first = try patterns.callInput(gpa, original);
    try testing.expectEqual(first, try patterns.callInput(gpa, original));
    var other = original;
    other.caller = .at(5);
    try testing.expect(first != try patterns.callInput(gpa, other));
    other = original;
    other.expression = .at(6);
    try testing.expect(first != try patterns.callInput(gpa, other));
    other = original;
    other.parameter.ordinal = 1;
    try testing.expect(first != try patterns.callInput(gpa, other));
    other = original;
    other.parameter.kind = .construction;
    try testing.expect(first != try patterns.callInput(gpa, other));
    other = original;
    other.placement = .{ .schedule = .at(7), .exit = .at(8) };
    try testing.expect(first != try patterns.callInput(gpa, other));
    const creator = try patterns.creatorResult(gpa, .at(1));
    try testing.expectEqual(creator, try patterns.creatorResult(gpa, .at(1)));
    try testing.expect(creator != try patterns.creatorResult(gpa, .at(2)));
}

test "simd runtime schema input keys preserve logical and positional namespaces" {
    const gpa = testing.allocator;
    var registry: RequestSchemaInputs = .{};
    defer registry.deinit(gpa);
    const first_key: InstanceKey = .{ .body = .{ .declaration = .at(4) }, .args = &.{.u8}, .self_ty = .poison };
    const owner = try registry.internContext(gpa, first_key);
    try testing.expectEqual(owner, try registry.internContext(gpa, first_key));
    var second_key = first_key;
    second_key.args = &.{.u16};
    const other_owner = try registry.internContext(gpa, second_key);
    try testing.expect(owner != other_owner);
    const question: RequestSchemaInputs.QuestionKey = .{ .owner = owner, .input = 0, .formal = owner, .formal_input = 0, .schema = false };
    const original = try registry.internQuestion(gpa, question);
    try testing.expectEqual(original, try registry.internQuestion(gpa, question));
    var distinct = question;
    distinct.owner = other_owner;
    try testing.expect(original != try registry.internQuestion(gpa, distinct));
    distinct = question;
    distinct.input = 1;
    try testing.expect(original != try registry.internQuestion(gpa, distinct));
    distinct = question;
    distinct.formal = other_owner;
    try testing.expect(original != try registry.internQuestion(gpa, distinct));
    distinct = question;
    distinct.formal_input = 1;
    try testing.expect(original != try registry.internQuestion(gpa, distinct));
    distinct = question;
    distinct.schema = true;
    try testing.expect(original != try registry.internQuestion(gpa, distinct));
    const parameter: RepresentationFacts.TypeParameterKey = .{ .owner = .at(8), .ordinal = 0 };
    const port = try registry.internPort(gpa, original, parameter, .u8, true);
    try testing.expectEqual(port, try registry.internPort(gpa, original, parameter, .u8, true));
    var other_parameter = parameter;
    other_parameter.ordinal = 1;
    const other_port = try registry.internPort(gpa, original, other_parameter, .u8, true);
    try testing.expect(port != other_port);
    other_parameter = parameter;
    other_parameter.kind = .construction;
    try testing.expect(port != try registry.internPort(gpa, original, other_parameter, .u8, true));
    const requests = [_]SchemaRequest{.{ .input = port, .path = &.{} }};
    const path = [_]ComponentProjection{.{ .type_argument = 0 }};
    const nested_requests = [_]SchemaRequest{.{ .input = port, .path = &path }};
    var requested = first_key;
    requested.schema_requests = &requests;
    var nested = first_key;
    nested.schema_requests = &nested_requests;
    try testing.expect(!first_key.eql(requested));
    try testing.expect(!requested.eql(nested));
    try testing.expect(first_key.hash() != requested.hash());
    try testing.expect(requested.hash() != nested.hash());
    const copied = try copyRequestPaths(SchemaRequest, gpa, &nested_requests);
    defer freeRequestPaths(gpa, copied);
    var same = first_key;
    same.schema_requests = copied;
    try testing.expect(nested.eql(same));
    try testing.expectEqual(nested.hash(), same.hash());
    var root_name: std.ArrayList(u8) = .empty;
    defer root_name.deinit(gpa);
    var nested_name: std.ArrayList(u8) = .empty;
    defer nested_name.deinit(gpa);
    try appendSchemaRequests(gpa, &root_name, &requests);
    try appendSchemaRequests(gpa, &nested_name, &nested_requests);
    try testing.expect(!std.mem.eql(u8, root_name.items, nested_name.items));
    var ordered = [_]SchemaRequest{ .{ .input = other_port, .path = &.{} }, .{ .input = port, .path = &path }, .{ .input = port, .path = &.{} } };
    std.mem.sort(SchemaRequest, &ordered, {}, schemaRequestLess);
    try testing.expectEqual(port, ordered[0].input);
    try testing.expectEqual(@as(usize, 0), ordered[0].path.len);
    try testing.expectEqual(port, ordered[1].input);
    try testing.expectEqual(other_port, ordered[2].input);
}

fn sharedPortPaths(gpa: std.mem.Allocator) !void {
    // No graph is needed to retain paths: only the pass allocator is used.
    var flow: RequestFlow = undefined;
    flow.gpa = gpa;
    var summaries = RequestSummaries.init(&flow);
    defer summaries.deinit();
    var path = [_]ComponentProjection{ .element, .{ .type_argument = 0 } };
    for (0..128) |i| {
        try summaries.addPort(.{ .value = @intCast(i) }, &path, @enumFromInt(i));
    }
    path[1] = .{ .type_argument = 1 };
    try summaries.addPort(.creator_result, &path, @enumFromInt(128));
    try summaries.addPort(.creator_result, &.{}, @enumFromInt(129));
    try testing.expectEqual(@as(usize, 2), summaries.port_paths.count());
    const ports = summaries.ports.items;
    try testing.expectEqual(@as(usize, 130), ports.len);
    try testing.expectEqual(@as(u32, 0), ports[0].path[1].type_argument);
    try testing.expectEqual(@as(u32, 1), ports[128].path[1].type_argument);
    for (ports[0..128], 0..) |port, i| {
        try testing.expect(port.path.ptr == ports[0].path.ptr);
        try testing.expectEqual(i, @as(usize, @intFromEnum(port.fact)));
        try testing.expectEqual(i + 1, @as(usize, @intFromEnum(port.origin)));
    }
}

test "request port paths share spelling without sharing origins or borrowing a walk" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, sharedPortPaths, .{});
}

fn viewStackOwnership(gpa: std.mem.Allocator) !void {
    const Context = struct {
        summaries: *RequestSummaries,

        fn input(_: @This(), _: InstanceId, parameter: u32, _: TypeId, _: *RequestViewEvaluator, _: RequestViewEvaluator.PathId) !?bool {
            return parameter == 1;
        }

        fn seed(_: @This(), _: TypeId, _: RequestValues.Seed, _: *RequestViewEvaluator, _: RequestViewEvaluator.PathId) !?bool {
            return null;
        }
    };
    var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
    defer out.deinit();
    var flow: RequestFlow = undefined;
    flow.gpa = gpa;
    flow.out = &out;
    var summaries = RequestSummaries.init(&flow);
    defer summaries.deinit();
    const context: Context = .{ .summaries = &summaries };
    var graph: RequestViewGraph = .{};
    defer graph.deinit(gpa);
    for (0..7) |i| _ = try graph.register(gpa, @enumFromInt(i), .at(0), .u8);
    graph.input(@enumFromInt(0), 0);
    graph.input(@enumFromInt(1), 1);
    // The first child has its own dependencies. The second must still be
    // visited after the child unwinds, even when it grows the shared stack.
    try graph.forward(gpa, @enumFromInt(0), @enumFromInt(2));
    try graph.forward(gpa, @enumFromInt(2), @enumFromInt(3));
    try graph.forward(gpa, @enumFromInt(1), @enumFromInt(3));
    try graph.forward(gpa, @enumFromInt(5), @enumFromInt(4));
    try graph.forward(gpa, @enumFromInt(4), @enumFromInt(5));
    try graph.forward(gpa, @enumFromInt(0), @enumFromInt(6));
    graph.freeze();
    var evaluator: RequestViewEvaluator = .{ .gpa = gpa, .graph = &graph };
    defer evaluator.deinit();
    const path = [_]ComponentProjection{.element};
    try testing.expectEqual(@as(?bool, true), try evaluator.componentMode(@enumFromInt(3), &path, context));
    try testing.expectEqual(@as(?bool, null), try evaluator.componentMode(@enumFromInt(4), &path, context));
    try testing.expectEqual(@as(?bool, false), try evaluator.componentMode(@enumFromInt(6), &path, context));
    const selector = try summaries.retainPortPath(&path);
    try testing.expectEqual(@as(?bool, true), try evaluator.portMode(@enumFromInt(3), selector, context));
    try testing.expectEqual(@as(?bool, null), try evaluator.portMode(@enumFromInt(4), selector, context));
    try testing.expectEqual(@as(?bool, false), try evaluator.portMode(@enumFromInt(6), selector, context));
    try testing.expectEqual(@as(usize, 1), evaluator.port_paths.count());
    try testing.expectEqual(@as(usize, 0), evaluator.frames.items.len);
    try testing.expectEqual(@as(usize, 0), evaluator.dependencies.items.len);
    try testing.expectEqual(@as(usize, 0), evaluator.active.count());
}

test "request view stack restores sibling ranges and releases failed allocations" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, viewStackOwnership, .{});
}

fn projectionDeltaOwnership(gpa: std.mem.Allocator) !void {
    var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
    defer out.deinit();
    out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
    const inner = try out.pool.arrayOf(.u8, 2);
    const outer = try out.pool.arrayOf(inner, 2);
    const typing = out.pool.view();
    // This probe consumes only array pool facts, patterns and the request graph;
    // it does not query source declarations, resolution or ownership data.
    const unused_program: ExpandedProgram = undefined;
    const unused_resolution: Resolution = undefined;
    const unused_disposals: DisposalPlan = undefined;
    var sink = Sink.init(gpa);
    var flow: RequestFlow = .{ .gpa = gpa, .program = &unused_program, .resolution = &unused_resolution, .typing = &typing, .disposals = &unused_disposals, .sink = &sink, .out = &out };
    defer flow.deinit();
    const a = try flow.values.add(&flow, outer, false);
    const b = try flow.values.add(&flow, outer, false);
    const c = try flow.values.add(&flow, outer, false);
    const d = try flow.values.add(&flow, outer, false);
    const a_child = try flow.values.project(&flow, a, .element);
    try flow.values.link(&flow, a, b, false);
    try flow.values.drain(&flow);
    const b_child = try flow.values.project(&flow, b, .element);
    try testing.expect(a_child != b_child);
    // New projections enqueue descendants while the original event is active.
    _ = try flow.values.project(&flow, a_child, .element);
    try flow.values.drain(&flow);
    const before = flow.values.shape_work.incident_visits;
    // A new incident edge after the first drain must carry the existing child.
    try flow.values.transport(&flow, a, c);
    try flow.values.drain(&flow);
    const c_child = try flow.values.project(&flow, c, .element);
    try testing.expect(c_child != a_child and c_child != b_child);
    try testing.expect(flow.values.shape_work.incident_visits > before);
    // A late seed must be processed even though each prior edge cursor is full.
    const requested = try flow.type_uses.patterns.array(gpa, true, .ordinary);
    const parent = try flow.type_uses.patterns.array(gpa, false, requested);
    try flow.values.seed(&flow, a, parent, .at(0));
    try flow.values.drain(&flow);
    flow.graph().solve();
    try testing.expect(flow.graph().lowerBound(flow.values.rootFact(a_child)));
    try testing.expect(flow.graph().lowerBound(flow.values.rootFact(c_child)));
    try testing.expect(!flow.graph().lowerBound(flow.values.rootFact(b_child)));
    const seeded = flow.values.shape_work.seed_visits;
    try flow.values.seed(&flow, a, parent, .at(1));
    try flow.values.drain(&flow);
    // Only the new parent seed reaches the child, and only its new seed
    // reaches the grandchild. Neither projection replays the first context.
    try testing.expectEqual(seeded + 2, flow.values.shape_work.seed_visits);
    // Another shape-only edge must create the complete descendant topology
    // without copying the earlier request across a logical call boundary.
    try flow.values.linkShape(&flow, a, d, .all);
    try flow.values.drain(&flow);
    const d_child = try flow.values.project(&flow, d, .element);
    _ = try flow.values.project(&flow, d_child, .element);
    try flow.values.drain(&flow);
    flow.graph().solve();
    try testing.expect(!flow.graph().lowerBound(flow.values.rootFact(d_child)));
    // A constructed output does not force its unobserved children across a
    // call. A later actual selection demands the matching formal component,
    // recursively, without making call-local root modes equivalent.
    const output = try flow.values.add(&flow, outer, false);
    try flow.values.linkCall(&flow, a, output);
    try flow.values.drain(&flow);
    try testing.expect(flow.values.childMap(output).get(.element) == null);
    var summaries = RequestSummaries.init(&flow);
    defer summaries.deinit();
    var call: RequestSummaries.Call = .{};
    defer call.outputs.deinit(gpa);
    try summaries.outputs(&call, flow.values.rootFact(a), flow.values.rootFact(output));
    try testing.expectEqual(@as(usize, 1), call.outputs.items.len);
    call.outputs.clearRetainingCapacity();
    const output_child = try flow.values.project(&flow, output, .element);
    _ = try flow.values.project(&flow, output_child, .element);
    try flow.values.drain(&flow);
    try summaries.outputs(&call, flow.values.rootFact(a), flow.values.rootFact(output));
    try testing.expectEqual(@as(usize, 3), call.outputs.items.len);
    flow.graph().solve();
    try testing.expect(!flow.graph().lowerBound(flow.values.rootFact(output_child)));
    const settled = flow.values.shape_work.incident_visits;
    try flow.values.drain(&flow);
    try testing.expectEqual(settled, flow.values.shape_work.incident_visits);
    try testing.expectEqual(@as(usize, 0), flow.values.pending.items.len);
    try testing.expectEqual(@as(usize, 0), flow.values.cursor);
    for (flow.values.projection_progress.items(.progress)) |entry| try testing.expect(!entry.queued);
}

fn unavailableProfileOverlayOwnership(gpa: std.mem.Allocator) !void {
    var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
    defer out.deinit();
    const inner = try out.pool.arrayOf(.u8, 2);
    const outer = try out.pool.arrayOf(inner, 2);
    const name = try gpa.dupe(u8, "profile-owner");
    out.builder.instances.append(gpa, .{ .key = .{ .body = .{ .declaration = .at(0) }, .args = &.{}, .self_ty = .poison }, .name = name }) catch |err| {
        gpa.free(name);
        return err;
    };
    const typing = out.pool.view();
    // This question consumes the type pool and profile recipes, not syntax,
    // name resolution, ownership, or physical value facts.
    const unused_program: ExpandedProgram = undefined;
    const unused_resolution: Resolution = undefined;
    const unused_disposals: DisposalPlan = undefined;
    var sink = Sink.init(gpa);
    var flow: RequestFlow = .{ .gpa = gpa, .program = &unused_program, .resolution = &unused_resolution, .typing = &typing, .disposals = &unused_disposals, .sink = &sink, .out = &out };
    defer flow.deinit();
    var summaries = RequestSummaries.init(&flow);
    defer summaries.deinit();
    var profiles = try RequestProfileBuilder.init(&summaries);
    defer profiles.deinit();
    const extra = try profiles.seeds.leaf(.unknown);
    const annotated = try profiles.annotation(.none, outer, extra);
    try testing.expectEqual(RequestProfileId.none, profiles.metadata.items[annotated.index()].recipe.overlay.parent);
    var inputs = [_]RequestProfileId{annotated};
    var arguments = [_]RepresentationFacts.FactId{@enumFromInt(0)};
    const call: RequestFlow.Call = .{ .caller = .at(0), .site = .{ .source = .at(0) }, .logical = .at(0), .arguments = &arguments, .result = null, .writebacks = &.{} };
    try profiles.bindRecursive(.at(0), .at(0), &call, &.{}, &inputs);
    try testing.expectEqual(annotated, inputs[0]);
    try testing.expectEqual(RequestProfiles.Mode.unknown, profiles.mode(inputs[0]));
    try testing.expectEqual(@as(usize, 0), profiles.families.items.len);
}

test "request profile recursive binding retains annotated unavailable aggregate origins" {
    try unavailableProfileOverlayOwnership(testing.allocator);
}

test "request profile unavailable annotation releases every failed allocation" {
    try testing.checkAllAllocationFailures(testing.allocator, unavailableProfileOverlayOwnership, .{});
}

test "request projection deltas preserve late edges descendants and written seeds" {
    try projectionDeltaOwnership(std.testing.allocator);
}

fn projectionLookupOwnership(gpa: std.mem.Allocator) !void {
    var values: RequestValues = .{};
    defer values.deinit(gpa);
    const parent: RequestValueId = @enumFromInt(0);
    try values.nodes.append(gpa, .{ .ty = .u8, .fact = @enumFromInt(0) });
    // Exercise the lookup itself without creating a particular nominal type.
    // Repeated probes of each prefix must preserve both identities and order.
    for (0..24) |i| {
        const key: ComponentProjection = .{ .type_argument = @intCast(i) };
        const child: RequestValueId = @enumFromInt(i + 1);
        try values.putChild(gpa, parent, key, child);
        try values.putChild(gpa, parent, key, child);
        var children = values.childMap(parent).iterator();
        for (0..i + 1) |offset| {
            const ordinal = i - offset;
            const expected: RequestValueId = @enumFromInt(ordinal + 1);
            const entry = children.next().?;
            try testing.expectEqual(expected, entry.value_ptr.*);
            try testing.expectEqual(expected, values.childMap(parent).get(.{ .type_argument = @intCast(ordinal) }).?);
        }
        try testing.expect(children.next() == null);
        try testing.expect(values.childMap(parent).get(.element) == null);
    }
    try testing.expectEqual(@as(usize, 24), values.projection_progress.len);
    try testing.expectEqual(@as(usize, 20), values.older_children.count());
}

test "request projection lookup preserves displaced children across growth and allocation failures" {
    try testing.checkAllAllocationFailures(testing.allocator, projectionLookupOwnership, .{});
}

test "request projection delta allocation failures preserve one pass owner" {
    var measured = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    try projectionDeltaOwnership(measured.allocator());
    try std.testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
    std.debug.print("projection delta allocation positions: {d}\n", .{measured.alloc_index});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, projectionDeltaOwnership, .{});
}

// The referent belongs to an exact source recipe and logical context; each
// observing runtime value retains its own independent request fact.
fn projectionRecipeObserverBound(gpa: std.mem.Allocator, count: usize) !void {
    var setup = std.heap.ArenaAllocator.init(gpa);
    defer setup.deinit();
    const temporary = setup.allocator();
    const source_mod = @import("../support/source.zig");
    const file_name = "tests/cmd/fixtures/simd_projection_recipe_seed.lin";
    const source: source_mod.Source = .{ .path = file_name, .text = try source_mod.readFileAlloc(std.testing.io, temporary, file_name) };
    var names: @import("../support/interner.zig").Interner = .empty;
    var sink = Sink.init(temporary);
    const tokens = try @import("../lexer/lexer.zig").tokenize(temporary, &source, .from(0), &sink, &names);
    var ast = try @import("../parser/parser.zig").parse(temporary, &source, .from(0), tokens, &sink);
    var resolved = try @import("resolve.zig").resolveTree(temporary, &ast, &sink);
    var checked = try typecheck.typecheckTree(temporary, &resolved, &sink);
    var disposals = try @import("../ownership/check.zig").checkTree(temporary, &resolved, &checked, &sink);
    defer disposals.deinit(temporary);
    try std.testing.expect(!sink.hasErrors());
    var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.reopen(gpa, &checked) };
    defer out.deinit();
    out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
    const declaration: DeclId = .at(0);
    try std.testing.expectEqualStrings("entry", resolved.expanded.ast.tokenText(resolved.expanded.ast.declName(declaration)));
    const instance = try out.builder.intern(.{ .body = .{ .declaration = declaration }, .args = &.{}, .self_ty = .poison }, &resolved.expanded, &out.pool);
    var flow: RequestFlow = .{ .gpa = gpa, .program = &resolved.expanded, .resolution = &resolved.resolution, .typing = &checked, .disposals = &disposals, .sink = &sink, .out = &out };
    defer flow.deinit();
    const inner = try out.pool.arrayOf(.u8, 2);
    const outer = try out.pool.arrayOf(inner, 2);
    const requested = try flow.type_uses.patterns.array(gpa, true, .ordinary);
    const parent = try flow.type_uses.patterns.array(gpa, false, requested);
    const recipe = try flow.type_uses.patterns.projected(gpa, parent, outer, .element);
    var observers: std.ArrayList(RequestValueId) = .empty;
    defer observers.deinit(gpa);
    for (0..count) |_| {
        const observer = try flow.values.add(&flow, inner, false);
        try observers.append(gpa, observer);
        try flow.values.seedAt(&flow, observer, recipe, instance.id, .written);
    }
    try flow.values.drain(&flow);
    // One referent and its selected child, plus the actual observers.
    try std.testing.expect(flow.values.nodes.len <= count + 2);
    const first_root = flow.values.projection_inputs.get(.{ .pattern = recipe, .context = instance.id, .kind = .written }).?;
    const other_instance = try out.builder.intern(.{ .body = .{ .declaration = DeclId.at(1) }, .args = &.{}, .self_ty = .poison }, &resolved.expanded, &out.pool);
    const contextual = try flow.values.add(&flow, inner, false);
    try flow.values.seedAt(&flow, contextual, recipe, other_instance.id, .written);
    const other_root = flow.values.projection_inputs.get(.{ .pattern = recipe, .context = other_instance.id, .kind = .written }).?;
    const constructed = try flow.values.add(&flow, inner, false);
    try flow.values.seedAt(&flow, constructed, recipe, instance.id, .construction);
    const construction_root = flow.values.projection_inputs.get(.{ .pattern = recipe, .context = instance.id, .kind = .construction }).?;
    try std.testing.expect(first_root != other_root and first_root != construction_root and other_root != construction_root);
    try flow.values.drain(&flow);
    const plain = try flow.values.add(&flow, inner, false);
    flow.graph().solve();
    for (observers.items, 0..) |observer, i| {
        try std.testing.expect(flow.graph().lowerBound(flow.values.rootFact(observer)));
        if (i != 0) try std.testing.expect(observer != observers.items[i - 1]);
        try std.testing.expect(flow.values.rootFact(observer) != flow.values.rootFact(plain));
    }
    try std.testing.expect(!flow.graph().lowerBound(flow.values.rootFact(plain)));
}

test "request projection recipes bound referents independently of observer count" {
    for ([_]usize{ 32, 64, 128 }) |count| try projectionRecipeObserverBound(std.testing.allocator, count);
}

test "request projection recipes release every allocation on failure" {
    var measured = std.testing.FailingAllocator.init(std.testing.allocator, .{});
    try projectionRecipeObserverBound(measured.allocator(), 8);
    try std.testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
    std.debug.print("projection recipe allocation positions: {d}\n", .{measured.alloc_index});
    try std.testing.checkAllAllocationFailures(std.testing.allocator, projectionRecipeObserverBound, .{@as(usize, 8)});
}

test "request projection value identities bound unused scalar topology allocation" {
    const gpa = std.testing.allocator;
    for ([_]usize{ 32, 64, 128 }) |count| {
        var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
        defer out.deinit();
        out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
        const typing = out.pool.view();
        const unused_program: ExpandedProgram = undefined;
        const unused_resolution: Resolution = undefined;
        const unused_disposals: DisposalPlan = undefined;
        var sink = Sink.init(gpa);
        var measured = std.testing.FailingAllocator.init(gpa, .{});
        var flow: RequestFlow = .{ .gpa = measured.allocator(), .program = &unused_program, .resolution = &unused_resolution, .typing = &typing, .disposals = &unused_disposals, .sink = &sink, .out = &out };
        {
            defer flow.deinit();
            var first: ?RepresentationFacts.FactId = null;
            var last: ?RepresentationFacts.FactId = null;
            for (0..count) |ordinal| {
                const fact = try flow.graph().add(ordinal == 0);
                const value = try flow.values.attach(&flow, fact, .u64);
                try std.testing.expectEqual(fact, flow.values.rootFact(value));
                if (ordinal == 0) first = fact;
                last = fact;
            }
            try flow.transport(first.?, last.?);
            flow.graph().solve();
            try std.testing.expect(flow.graph().lowerBound(last.?));
            const live = measured.allocated_bytes - measured.freed_bytes;
            std.debug.print("scalar request identities={d} live_bytes={d}\n", .{ count, live });
            // Typed identities plus their lookup must not allocate empty
            // projection maps, incident runs and seed storage for each scalar.
            try std.testing.expect(live <= 64 * count);
        }
        try std.testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
    }
}

test "request projection child lookup allocation follows actual scoped keys" {
    const gpa = std.testing.allocator;
    for ([_]usize{ 32, 64, 128 }) |count| {
        var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
        defer out.deinit();
        out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
        const array = try out.pool.arrayOf(.u64, 2);
        const typing = out.pool.view();
        const unused_program: ExpandedProgram = undefined;
        const unused_resolution: Resolution = undefined;
        const unused_disposals: DisposalPlan = undefined;
        var sink = Sink.init(gpa);
        var measured = std.testing.FailingAllocator.init(gpa, .{});
        var flow: RequestFlow = .{ .gpa = measured.allocator(), .program = &unused_program, .resolution = &unused_resolution, .typing = &typing, .disposals = &unused_disposals, .sink = &sink, .out = &out };
        {
            defer flow.deinit();
            var first: ?RequestValueId = null;
            var last: ?RequestValueId = null;
            for (0..count) |_| {
                const parent = try flow.values.add(&flow, array, false);
                const child = try flow.values.project(&flow, parent, .element);
                try std.testing.expectEqual(child, flow.values.childMap(parent).get(.element).?);
                var children = flow.values.childMap(parent).iterator();
                try std.testing.expectEqual(child, children.next().?.value_ptr.*);
                try std.testing.expect(children.next() == null);
                if (first == null) first = child;
                if (last) |previous| try std.testing.expect(previous != child);
                last = child;
            }
            try flow.values.drain(&flow);
            try flow.graph().connect(try flow.graph().add(true), flow.values.rootFact(first.?));
            flow.graph().solve();
            try std.testing.expect(flow.graph().lowerBound(flow.values.rootFact(first.?)));
            try std.testing.expect(!flow.graph().lowerBound(flow.values.rootFact(last.?)));
            const live = measured.allocated_bytes - measured.freed_bytes;
            std.debug.print("scoped projection keys={d} live_bytes={d}\n", .{ count, live });
            try std.testing.expect(live <= 256 * count);
        }
        try std.testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
    }
}

test "request projection incident append allocation follows actual endpoint pairs" {
    const gpa = std.testing.allocator;
    for ([_]usize{ 32, 64, 128 }) |count| {
        var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
        defer out.deinit();
        out.builder.representation_graph = RepresentationFacts.Graph.init(gpa);
        const array = try out.pool.arrayOf(.u64, 2);
        const typing = out.pool.view();
        const unused_program: ExpandedProgram = undefined;
        const unused_resolution: Resolution = undefined;
        const unused_disposals: DisposalPlan = undefined;
        var sink = Sink.init(gpa);
        var measured = std.testing.FailingAllocator.init(gpa, .{});
        var flow: RequestFlow = .{ .gpa = measured.allocator(), .program = &unused_program, .resolution = &unused_resolution, .typing = &typing, .disposals = &unused_disposals, .sink = &sink, .out = &out };
        {
            defer flow.deinit();
            const parents = try gpa.alloc(RequestValueId, 2 * count);
            defer gpa.free(parents);
            for (parents) |*parent| {
                parent.* = try flow.values.add(&flow, array, false);
                _ = try flow.values.ensureTopology(measured.allocator(), parent.*);
            }
            // The actual edge domain is known here. Inserting within its
            // reserved global capacity must not create per-value buffers.
            try flow.values.edges.ensureUnusedCapacity(measured.allocator(), count);
            const before = measured.allocated_bytes - measured.freed_bytes;
            for (0..count) |i| {
                try flow.values.linkShape(&flow, parents[i], parents[count + i], .all);
                try flow.values.linkShape(&flow, parents[i], parents[count + i], .all);
            }
            const appended = measured.allocated_bytes - measured.freed_bytes - before;
            std.debug.print("incident endpoint pairs={d} append_bytes={d}\n", .{ count, appended });
            try std.testing.expectEqual(count, flow.values.edges.count());
            try std.testing.expect(appended <= 16 * count);
            try flow.graph().connect(try flow.graph().add(true), flow.values.rootFact(parents[0]));
            flow.graph().solve();
            try std.testing.expect(flow.graph().lowerBound(flow.values.rootFact(parents[0])));
            try std.testing.expect(!flow.graph().lowerBound(flow.values.rootFact(parents[count])));
        }
        try std.testing.expectEqual(measured.allocated_bytes, measured.freed_bytes);
    }
}

test "columnar field preparation leaves unrelated generic parts unwritten" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: @import("../support/source.zig").Source = .{ .path = "qualified_fields.lin", .text =
        \\pub struct Deferred[T] { item: T }
        \\@(copyable)
        \\struct Particle { id: UInt8, mass: Float64 }
        \\pub struct Batch { particles: @soa [Particle; 2] }
        \\fn main() -> UInt8 { 0 }
    };
    var names: @import("../support/interner.zig").Interner = .empty;
    var checked = Sink.init(gpa);
    const tokens = try @import("../lexer/lexer.zig").tokenize(gpa, &source, .from(0), &checked, &names);
    var ast = try @import("../parser/parser.zig").parse(gpa, &source, .from(0), tokens, &checked);
    var resolved = try @import("resolve.zig").resolveTree(gpa, &ast, &checked);
    defer resolved.deinit(gpa);
    var typing = try typecheck.typecheckTree(gpa, &resolved, &checked);
    defer typing.deinit(gpa);
    try testing.expect(!checked.hasErrors());
    const tree = &resolved.expanded.ast;
    var lazy_decl: DeclId = .none;
    for (0..tree.declCount()) |ordinal| {
        const decl = DeclId.at(@intCast(ordinal));
        if (std.mem.eql(u8, tree.tokenText(tree.declName(decl)), "Deferred")) lazy_decl = decl;
    }
    try testing.expect(lazy_decl != .none);

    var pool = try Typing.Builder.reopen(gpa, &typing);
    defer pool.deinit();
    const template = pool.typeOfDecl(lazy_decl) orelse return error.MissingDeferredTemplate;
    const parameter = pool.view().fieldType(template, 0);
    const deferred = try pool.instantiate(template, lazy_decl, &.{parameter});
    try testing.expect(pool.isShell(deferred));

    var prepared = Sink.init(gpa);
    try prepareQualifiedFields(&prepared, &resolved.expanded, &typing, &pool);
    try testing.expect(!prepared.hasErrors());
    try testing.expect(pool.isShell(deferred));
}
