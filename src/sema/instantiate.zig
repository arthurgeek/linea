const std = @import("std");
const testing = std.testing;

const Chain = @import("../support/chain.zig").Chain;
const types_mod = @import("types.zig");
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
            self.items.shrinkRetainingCapacity(at);
        }

        /// Opens a slot for `binding`, filled at a site whose own slots begin
        /// at `site`, and answers its index.
        pub fn open(self: *Self, gpa: std.mem.Allocator, site: usize, binding: BindingId, wrote: ExprId, instance: Under, value: Value) std.mem.Allocator.Error!usize {
            const at = self.items.items.len;
            try self.items.append(gpa, .{ .binding = binding, .wrote = wrote, .instance = instance, .value = value, .site = site });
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
            for (self.items.items[entered.from..entered.until]) |*hidden| hidden.hidden += 1;
            return entered;
        }

        pub fn leave(self: *Self, entered: Entered, instance: *Under) void {
            for (self.items.items[entered.from..entered.until]) |*hidden| hidden.hidden -= 1;
            instance.* = entered.instance;
        }
    };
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

/// A sparse, statically demanded component path. Element denotes a summary,
/// never an individual runtime lane. These keys do not participate in TypeIds.
fn appendComponentRequests(gpa: std.mem.Allocator, out: *std.ArrayList(u8), requests: []const ComponentRequest) !void {
    if (requests.len == 0) return;
    try out.appendSlice(gpa, "!components[");
    for (requests) |request| {
        try out.print(gpa, "{d}", .{request.parameter});
        for (request.path) |step| switch (step) {
            .field => |ordinal| try out.print(gpa, ".f{d}", .{ordinal.index()}),
            .element => try out.appendSlice(gpa, ".e"),
            .type_argument => |ordinal| try out.print(gpa, ".t{d}", .{ordinal}),
        };
        try out.append(gpa, ';');
    }
    try out.append(gpa, ']');
}

pub const ComponentProjection = union(enum) {
    field: types_mod.FieldOrdinal,
    element,
    /// Compile-time application port. It names no stored/runtime field.
    type_argument: u32,
};
const ComponentRequest = struct { parameter: u32, path: []const ComponentProjection };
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
            if (a.request.parameter.ordinal != b.request.parameter.ordinal) return a.request.parameter.ordinal < b.request.parameter.ordinal;
            return componentRequestLess({}, .{ .parameter = 0, .path = a.request.path }, .{ .parameter = 0, .path = b.request.path });
        }
    }.less);
    try out.appendSlice(gpa, "!types[");
    for (named) |row| {
        const request = row.request;
        try out.print(gpa, "{d}:{s}:{d}", .{ row.owner.len, row.owner, request.parameter.ordinal });
        for (request.path) |step| switch (step) {
            .field => |ordinal| try out.print(gpa, ".f{d}", .{ordinal.index()}),
            .element => try out.appendSlice(gpa, ".e"),
            .type_argument => |ordinal| try out.print(gpa, ".t{d}", .{ordinal}),
        };
        try out.append(gpa, ';');
    }
    try out.append(gpa, ']');
}

fn hashProjection(hash: *std.hash.Wyhash, projection: ComponentProjection) void {
    const tag_byte: u8 = @intFromEnum(std.meta.activeTag(projection));
    hash.update(&.{tag_byte});
    switch (projection) {
        .element => {},
        .field => |ordinal| hash.update(std.mem.asBytes(&@as(u32, ordinal.index()))),
        .type_argument => |ordinal| hash.update(std.mem.asBytes(&ordinal)),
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
        const x: u64 = switch (left) {
            .element => 0,
            .field => |ordinal| @as(u64, ordinal.index()) * 2 + 1,
            .type_argument => |ordinal| @as(u64, ordinal) * 2 + 2,
        };
        const y: u64 = switch (right) {
            .element => 0,
            .field => |ordinal| @as(u64, ordinal.index()) * 2 + 1,
            .type_argument => |ordinal| @as(u64, ordinal) * 2 + 2,
        };
        if (x != y) return x < y;
    }
    return a.path.len < b.path.len;
}

pub const InstanceKey = struct {
    /// Canonical parameter/component order for this concrete logical body.
    /// These bits belong to positions, never to the shared logical TypeIds.
    representations: []const bool = &.{},
    component_requests: []const ComponentRequest = &.{},
    type_requests: []const TypeRequest = &.{},
    body: BodyOrigin,
    args: []const TypeId,
    self_ty: TypeId,
    impl_args: []const TypeId = &.{},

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
        h.update(std.mem.asBytes(&self.component_requests.len));
        for (self.component_requests) |request| {
            h.update(std.mem.asBytes(&request.parameter));
            h.update(std.mem.asBytes(&request.path.len));
            for (request.path) |step| hashProjection(&h, step);
        }
        h.update(std.mem.asBytes(&self.type_requests.len));
        for (self.type_requests) |request| {
            std.hash.autoHash(&h, request.parameter);
            h.update(std.mem.asBytes(&request.path.len));
            for (request.path) |step| hashProjection(&h, step);
        }
        return h.final();
    }

    fn eql(self: InstanceKey, other: InstanceKey) bool {
        return std.meta.eql(self.body, other.body) and
            self.self_ty == other.self_ty and
            std.mem.eql(TypeId, self.args, other.args) and
            std.mem.eql(TypeId, self.impl_args, other.impl_args) and
            std.mem.eql(bool, self.representations, other.representations) and
            componentRequestsEqual(self.component_requests, other.component_requests) and
            typeRequestsEqual(self.type_requests, other.type_requests);
    }
};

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

/// One discovered instance: its identity, and the symbol derived from it.
pub const Instance = struct {
    key: InstanceKey,
    name: []const u8,
};

/// A position in the instance set, in first-discovery order.
pub const InstanceId = @import("ids.zig").InstanceId;

/// The finished instance set, and the one way a later pass reaches it.
///
/// Immutable by shape rather than by promise: this view holds no interner, so
/// a consumer holding it can ask which instances exist and cannot cause one
/// to. Lowering resolves keys through this view rather than the instance
/// builder; missing required keys are compiler defects.
pub const InstanceTable = struct {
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

    pub fn modeFor(self: *const InstanceTable, instance: InstanceId, expression: ExprId) bool {
        return self.modeAt(instance, expression, null);
    }

    pub fn modeAt(self: *const InstanceTable, instance: InstanceId, expression: ExprId, placement: ?@import("../ownership/cfg.zig").Placement) bool {
        const facts = self.factsFor(instance) orelse
            @panic("compiler defect: representation instance was not discovered");
        const graph = self.representation_graph orelse
            @panic("compiler defect: representation graph was not retained");
        if (placement) |site| {
            const fact = facts.placed_expressions.get(.{ .expression = expression, .placement = site }) orelse
                @panic("compiler defect: placed SIMD expression fact was not discovered");
            std.debug.assert(facts.state == .sealed);
            return graph.qualified(fact);
        }
        return facts.expressionMode(graph, expression);
    }

    pub fn callAt(self: *const InstanceTable, instance: InstanceId, expression: ExprId, placement: ?@import("../ownership/cfg.zig").Placement) ?InstanceId {
        const facts = self.factsFor(instance) orelse return null;
        std.debug.assert(facts.state == .sealed);
        return if (placement) |site|
            facts.placed_calls.get(.{ .expression = expression, .placement = site })
        else
            facts.calls.get(expression);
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

/// Observed pass-owned work, not a promise of a zero-cost ordinary path.
/// The counts include scratch values/patterns before final publication.
const RequestWork = if (@import("builtin").is_test) struct {
    values: usize = 0,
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
} else void;

pub const TableBuilder = struct {
    gpa: std.mem.Allocator,
    /// Pass-local symbol context, cleared before returning the instance set.
    request_owner_names: ?*TypeRequestOwnerNames = null,
    instances: std.ArrayList(Instance) = .empty,
    /// Actual checked logical-body walks, retained for focused cost evidence.
    discovery_visits: usize = 0,
    /// Concrete request variants actually constructed, before publication.
    request_contexts_created: usize = 0,
    request_work: RequestWork = if (@import("builtin").is_test) .{} else {},
    roots: std.AutoHashMapUnmanaged(InstanceId, void) = .empty,
    reference_targets: std.ArrayList(InstanceId) = .empty,
    reference_ranges: std.ArrayList(InstanceReferences) = .empty,
    representation_facts: RepresentationMap = .empty,
    representation_graph: RepresentationFacts.Graph,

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
        return .{ .gpa = gpa, .representation_graph = RepresentationFacts.Graph.init(gpa) };
    }

    pub fn deinit(self: *TableBuilder) void {
        self.roots.deinit(self.gpa);
        self.reference_targets.deinit(self.gpa);
        self.reference_ranges.deinit(self.gpa);
        for (self.instances.items) |i| {
            self.gpa.free(i.key.args);
            self.gpa.free(i.key.impl_args);
            self.gpa.free(i.key.representations);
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
        self.representation_graph.deinit();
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
            key.component_requests = &.{};
            key.type_requests = &.{};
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
        const owned_components = try copyComponentRequests(self.gpa, key.component_requests);
        errdefer freeComponentRequests(self.gpa, owned_components);
        const owned_type_requests = try copyTypeRequests(self.gpa, key.type_requests);
        errdefer freeTypeRequests(self.gpa, owned_type_requests);
        const request_scope: ?TypeRequestSymbolScope = if (owned_type_requests.len == 0) null else scope: {
            const names = self.request_owner_names orelse @panic("compiler defect: type requests outside source instance discovery");
            break :scope names.scope(key.body, pool);
        };
        const name = switch (key.body) {
            .declaration => |decl| try symbolFor(self.gpa, &program.ast, program, decl, owned, pool, key.self_ty, owned_impl, owned_modes, owned_components, owned_type_requests, request_scope),
            .closure => |closure| try symbolForGenerated(self.gpa, .lambda, .{ .closure = closure }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .closure_release => |closure| try symbolForGenerated(self.gpa, .closure_release, .{ .type = closure }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .constructor => |constructor| try symbolForGenerated(self.gpa, .constructor, .{ .constructor = constructor.id }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .erased_entry => |entry| try symbolForGenerated(self.gpa, .closure_entry, .{ .type = entry.callable }, &.{entry.signature}, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .erased_settle => |callable| try symbolForGenerated(self.gpa, .closure_settle, .{ .type = callable }, owned, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
            .built_in => |built_in| try symbolForGenerated(self.gpa, .built_in, .{ .member = .{ .program = program, .trait = built_in.trait, .member = built_in.member } }, &.{built_in.receiver}, key.self_ty, owned_impl, pool, owned_modes, owned_components, owned_type_requests, request_scope),
        };
        errdefer self.gpa.free(name);
        const claimed: u32 = @intCast(self.instances.items.len);
        try self.instances.append(self.gpa, .{
            .key = .{ .body = key.body, .args = owned, .self_ty = key.self_ty, .impl_args = owned_impl, .representations = owned_modes, .component_requests = owned_components, .type_requests = owned_type_requests },
            .name = name,
        });
        errdefer _ = self.instances.pop();
        try self.keyed.note(self.gpa, filed, claimed);
        return .{ .id = InstanceId.at(claimed), .fresh = true };
    }

    /// The finished view. The builder still owns the memory; nothing about the
    /// view can grow it.
    pub fn table(self: *const TableBuilder) InstanceTable {
        return .{ .representation_facts = &self.representation_facts, .representation_graph = &self.representation_graph, .instances = self.instances.items, .keyed = &self.keyed, .release_plans = &self.release_plans, .implementation_rows = self.implementation_rows, .zeroed_allocator = self.zeroed_allocator, .extern_symbols = self.extern_symbols };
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

    pub fn deinit(self: *Instantiation) void {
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
    var out: Instantiation = .{
        .builder = TableBuilder.init(gpa),
        .pool = try Typing.Builder.reopen(gpa, typing),
    };
    errdefer out.deinit();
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
            for (program.modules, 0..) |_, module_index| {
                if (publishes and ModuleId.from(module_index) != program.source.primary) continue;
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
        .tests, .benchmarks => try seedDispatcher(&out, program, resolution, typing),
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
                    const report = generatedCall(program, "report");
                    if (report != DeclId.none) _ = try internRoot(&out, program, report, &.{held});
                }
            }
        }
    }

    try settleRepresentationRequests(gpa, program, resolution, typing, disposals, sink, &out);

    // Type sizes require the complete pool. Missing implementations were
    // reported at their call sites during instance discovery.
    try reportOversizedTypes(sink, program, &out.pool, @intCast(typing.pool.len), &typing.written_arrays);

    out.builder.request_owner_names = null;
    try out.pool.seal();
    return out;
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

/// Generated entry functions are resolved once per dispatcher. A linear
/// benchmark error is released after formatting. A discardable error can
/// be reported without imposing a Release implementation.
pub const CaseReporters = struct {
    ordinary: DeclId,
    failure: DeclId,
    failure_type: DeclId,
    measurement: DeclId,
    owned_measurement: DeclId,

    pub fn init(program: *const ExpandedProgram) CaseReporters {
        return .{
            .ordinary = generatedCall(program, "ran"),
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
        if (!benchmark) return if (self.isFailure(typing, failure)) self.failure else self.ordinary;
        return if (typing.capabilityOf(failure) == .linear) self.owned_measurement else self.measurement;
    }
};

fn seedDispatcher(
    self: *Instantiation,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
) !void {
    const selected = generatedCall(program, "selected");
    const reporters = CaseReporters.init(program);
    for (resolution.tests) |test_case| {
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
    _ = try walk.through(source.returns);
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
        _ = try walk.through(typing.bindingType(parameter));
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

    fn internCalled(self: *Discovery, expression: ExprId, key: InstanceKey) !void {
        const target = try self.table.intern(key, self.program, self.pool);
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
        _ = try self.through(self.typing.exprType(id));

        // A checked constant contributes its retained value and concrete type,
        // with no calls or dependencies left to discover in its initializer.
        if (self.typing.constantValue(self.resolution.targetOf(id)) != null) return;

        if (self.calls.functionValueOf(self.typing, id)) |value| {
            switch (value.target) {
                .constructor => |constructor| {
                    _ = try self.reference(.{ .body = .{ .constructor = constructor }, .args = self.instance.args, .self_ty = self.instance.self_ty, .impl_args = self.instance.impl_args });
                },
                .closure => try self.closureReached(value.closure_type, null),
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

            .lambda => for (self.ast.lambda(id).captures) |capture| try self.expr(capture.source),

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
            .grouped, .negate, .not, .marked, .field, .dereference, .copy_, .borrow, .panic, .from_end => try self.expr(self.ast.unaryOperand(id)),
            .panic_at => {
                const operands = self.ast.binary(id);
                try self.expr(operands.lhs);
                try self.expr(operands.rhs);
            },
            .variant_ref => {},

            .interp => for (self.ast.interpolation(id).pieces) |part| try self.expr(part),
            .array_literal, .tuple_literal => for (self.ast.call(id).args) |part| try self.expr(part),
            .struct_literal => {
                const fields = self.ast.call(id).args;
                var i: usize = 1;
                while (i < fields.len) : (i += 2) try self.expr(fields[i]);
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

    fn call(self: *Discovery, id: ExprId) std.mem.Allocator.Error!void {
        const call_node = self.ast.call(id);
        const normal = self.calls.callOf(self.typing, id) orelse {
            for (call_node.args) |arg| try self.expr(arg);
            return;
        };
        if (normal.target.calleeIsValue()) try self.expr(call_node.callee);
        for (normal.args) |arg| {
            if (arg != ExprId.none) try self.expr(arg);
        }

        const named = switch (normal.target) {
            .closure_recovery, .array_view, .array_length => return,
            .declared => |decl| decl,
            .closure => return self.closureReached(self.typing.exprType(call_node.callee), id),
            // A callable typed by a generic parameter reaches the closure body
            // that parameter settles to; any other callable is called
            // indirectly and names no body.
            .generic_callable => |parameter| return self.closureReached(parameter, id),
            .indirect, .erased => return,
        };
        if (try self.renderedInterpolation(id, named)) return;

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
            _ = try self.reference(.{ .body = body, .args = &.{}, .self_ty = .poison });
            return;
        }
        if (self.typing.lowers(decl) and !self.raw_accesses.selectsGpu(decl)) return;
        if (self.ast.declBody(decl) == ExprId.none and !self.ast.declIsExtern(decl)) return;
        const recorded = normal.selection.own_args;
        const args = try self.gpa.alloc(TypeId, recorded.len);
        defer self.gpa.free(args);
        for (recorded, 0..) |arg, i| args[i] = try self.through(arg);
        try self.internCalled(id, .{ .body = .{ .declaration = decl }, .args = args, .self_ty = held, .impl_args = impl_args });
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
        const report = generatedCall(self.program, "report");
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

        switch (tag) {
            .eq, .ne => if (try self.implemented(equality, equals, &.{}, operand, id)) |found|
                try self.internImplemented(found),
            .lt, .gt => if (try self.implemented(comparable, less, &.{}, operand, id)) |found|
                try self.internImplemented(found),
            .le, .ge => {
                if (try self.implemented(comparable, less, &.{}, operand, id)) |found|
                    try self.internImplemented(found);
                if (try self.implemented(equality, equals, &.{}, operand, id)) |equal|
                    try self.internImplemented(equal);
            },
            else => unreachable,
        }
    }

    fn walkFor(self: *Discovery, id: ExprId, tag: node.Expr.Tag, head: ExprId) std.mem.Allocator.Error!void {
        const walked = try self.through(self.typing.exprType(head));
        try self.expr(head);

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
            if (try self.implemented(iterator, next, &.{}, walked, id)) |steps|
                try self.internImplemented(steps);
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

/// Producer-owned request topology and logical call sites. Shared summaries
/// settle before root-reachable concrete contexts are materialized.
const RequestFlow = struct {
    const FactId = RepresentationFacts.FactId;
    const Writeback = struct { parameter: u32, destination: FactId };
    const Call = struct {
        caller: InstanceId,
        expression: ExprId,
        placement: ?@import("../ownership/cfg.zig").Placement = null,
        logical: InstanceId,
        arguments: []FactId,
        result: ?FactId,
        writebacks: []Writeback,
        type_arguments: std.AutoHashMapUnmanaged(RepresentationFacts.TypeParameterKey, FactId) = .empty,
    };

    gpa: std.mem.Allocator,
    program: *const ExpandedProgram,
    resolution: *const Resolution,
    typing: *const Typing,
    disposals: *const DisposalPlan,
    sink: *Sink,
    out: *Instantiation,
    logical_origins: std.AutoHashMapUnmanaged(InstanceId, InstanceId) = .empty,
    values: RequestValues = .{},
    views: RequestViewGraph = .{},
    view_owner: InstanceId = .none,
    view_bodies: std.AutoHashMapUnmanaged(InstanceId, void) = .empty,
    view_site: ?struct { expression: ExprId, site: @import("../ownership/cfg.zig").ValueFlow.ValueSite } = null,
    type_uses: RequestTypeUses = .{},
    type_demands: std.ArrayList(TypeDemand) = .empty,
    calls: std.ArrayList(Call) = .empty,
    const TypeDemand = struct { owner: InstanceId, parameter: RepresentationFacts.TypeParameterKey };

    fn typeInput(self: *RequestFlow, owner: InstanceId, parameter: RepresentationFacts.TypeParameterKey, ty: TypeId) !RequestValues.ValueId {
        const facts = self.out.builder.representation_facts.get(owner).?;
        if (facts.type_parameters.get(parameter)) |known| return self.values.by_fact.get(known).?;
        const value = try self.values.add(self, ty, false);
        try facts.type_parameters.put(self.gpa, parameter, self.values.rootFact(value));
        try self.type_demands.append(self.gpa, .{ .owner = owner, .parameter = parameter });
        return value;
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
    fn publish(self: *RequestFlow, canonical: []const InstanceId) !void {
        const builder = &self.out.builder;
        const count = builder.instances.items.len;
        std.debug.assert(canonical.len == count);
        const kept = try self.gpa.alloc(bool, count);
        defer self.gpa.free(kept);
        @memset(kept, false);
        const remap = try self.gpa.alloc(InstanceId, count);
        defer self.gpa.free(remap);
        @memset(remap, .none);
        var reached: std.ArrayList(InstanceId) = .empty;
        defer reached.deinit(self.gpa);
        try reached.ensureTotalCapacity(self.gpa, count);
        var roots = builder.roots.keyIterator();
        while (roots.next()) |root| {
            const selected = canonical[root.index()];
            if (remap[selected.index()] != .none) continue;
            remap[selected.index()] = selected;
            reached.appendAssumeCapacity(selected);
        }
        var cursor: usize = 0;
        while (cursor < reached.items.len) : (cursor += 1) {
            const owner = reached.items[cursor];
            const facts = builder.representation_facts.get(owner).?;
            var calls = facts.calls.valueIterator();
            while (calls.next()) |callee| {
                const selected = canonical[callee.index()];
                if (remap[selected.index()] != .none) continue;
                remap[selected.index()] = selected;
                reached.appendAssumeCapacity(selected);
            }
            var placed_calls = facts.placed_calls.valueIterator();
            while (placed_calls.next()) |callee| {
                const selected = canonical[callee.index()];
                if (remap[selected.index()] != .none) continue;
                remap[selected.index()] = selected;
                reached.appendAssumeCapacity(selected);
            }
            const logical = self.logical_origins.get(owner) orelse owner;
            const refs = builder.reference_ranges.items[logical.index()];
            for (builder.reference_targets.items[refs.start..refs.end]) |callee| {
                const selected = canonical[callee.index()];
                if (remap[selected.index()] != .none) continue;
                remap[selected.index()] = selected;
                reached.appendAssumeCapacity(selected);
            }
            if (builder.release_plans.get(owner)) |plan| for (plan.calls) |call| {
                const selected = canonical[call.callee.index()];
                if (remap[selected.index()] != .none) continue;
                remap[selected.index()] = selected;
                reached.appendAssumeCapacity(selected);
            };
        }
        // Stable original order keeps identity numbering deterministic. Allocate
        // every replacement before transferring ownership or mutating facts.
        var instances: std.ArrayList(Instance) = .empty;
        errdefer instances.deinit(self.gpa);
        try instances.ensureTotalCapacity(self.gpa, reached.items.len);
        var keyed: Chain(.newest_first) = .empty;
        errdefer keyed.deinit(self.gpa);
        try keyed.reserve(self.gpa, @intCast(reached.items.len), reached.items.len);
        for (builder.instances.items, 0..) |instance, old| {
            if (remap[old] == .none) continue;
            std.debug.assert(canonical[old].index() == old);
            kept[old] = true;
            const id = InstanceId.at(@intCast(instances.items.len));
            remap[old] = id;
            try keyed.note(self.gpa, instance.key.hash(), @intCast(id.index()));
            instances.appendAssumeCapacity(instance);
        }
        // Alias remaps are needed by calls/references, but aliases do not
        // transfer ownership of another retained instance's key or fact row.
        for (0..count) |old| if (!kept[old]) {
            remap[old] = remap[canonical[old].index()];
        };
        var published_facts: RepresentationMap = .empty;
        errdefer published_facts.deinit(self.gpa);
        try published_facts.ensureTotalCapacity(self.gpa, @intCast(reached.items.len));
        var published_roots: std.AutoHashMapUnmanaged(InstanceId, void) = .empty;
        errdefer published_roots.deinit(self.gpa);
        try published_roots.ensureTotalCapacity(self.gpa, builder.roots.count());
        roots = builder.roots.keyIterator();
        while (roots.next()) |root| published_roots.putAssumeCapacity(remap[root.index()], {});
        var published_plans: std.AutoHashMapUnmanaged(InstanceId, ClosureReleasePlan) = .empty;
        errdefer {
            var plans = published_plans.valueIterator();
            while (plans.next()) |plan| self.gpa.free(plan.calls);
            published_plans.deinit(self.gpa);
        }
        try published_plans.ensureTotalCapacity(self.gpa, builder.release_plans.count());
        var old_plans = builder.release_plans.iterator();
        while (old_plans.next()) |entry| {
            if (!kept[entry.key_ptr.index()]) continue;
            const id = remap[entry.key_ptr.index()];
            if (id == .none) continue;
            const calls = try self.gpa.dupe(ClosureReleaseCall, entry.value_ptr.calls);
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
        for (builder.instances.items, 0..) |instance, old| if (!kept[old]) {
            self.gpa.free(instance.key.args);
            self.gpa.free(instance.key.impl_args);
            self.gpa.free(instance.key.representations);
            freeComponentRequests(self.gpa, instance.key.component_requests);
            freeTypeRequests(self.gpa, instance.key.type_requests);
            self.gpa.free(instance.name);
        };
        old_facts = builder.representation_facts.iterator();
        while (old_facts.next()) |entry| if (!kept[entry.key_ptr.index()]) {
            entry.value_ptr.*.deinit(self.gpa);
            self.gpa.destroy(entry.value_ptr.*);
        };
        var plans = builder.release_plans.valueIterator();
        while (plans.next()) |plan| self.gpa.free(plan.calls);
        builder.instances.deinit(self.gpa);
        builder.keyed.deinit(self.gpa);
        builder.representation_facts.deinit(self.gpa);
        builder.release_plans.deinit(self.gpa);
        builder.roots.deinit(self.gpa);
        builder.instances = instances;
        builder.keyed = keyed;
        builder.representation_facts = published_facts;
        builder.release_plans = published_plans;
        builder.roots = published_roots;
        builder.reference_targets.clearAndFree(self.gpa);
        builder.reference_ranges.clearAndFree(self.gpa);
    }

    fn deinit(self: *RequestFlow) void {
        self.type_demands.deinit(self.gpa);
        self.type_uses.deinit(self.gpa);
        self.values.deinit(self.gpa);
        self.views.deinit(self.gpa);
        self.view_bodies.deinit(self.gpa);
        self.logical_origins.deinit(self.gpa);
        for (self.calls.items) |*call| {
            self.gpa.free(call.arguments);
            self.gpa.free(call.writebacks);
            call.type_arguments.deinit(self.gpa);
        }
        self.calls.deinit(self.gpa);
    }

    fn graph(self: *RequestFlow) *RepresentationFacts.Graph {
        return &self.out.builder.representation_graph;
    }

    fn createValue(self: *RequestFlow, ty: TypeId, request: bool) !FactId {
        const value_id = try self.values.add(self, ty, request);
        const fact = self.values.rootFact(value_id);
        if (self.view_owner != .none) _ = try self.views.register(self.gpa, fact, self.view_owner, ty);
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
    fn closeTypeInputs(self: *RequestFlow, logical_count: usize) !void {
        const incoming = try self.gpa.alloc(std.ArrayList(usize), logical_count);
        defer {
            for (incoming) |*sites| sites.deinit(self.gpa);
            self.gpa.free(incoming);
        }
        @memset(incoming, .empty);
        for (self.calls.items, 0..) |call, ordinal| try incoming[call.logical.index()].append(self.gpa, ordinal);
        var cursor: usize = 0;
        while (true) {
            try self.values.drain(self);
            if (self.type_uses.admission_cursor < self.type_uses.pending_admissions.items.len) {
                try self.type_uses.closeAdmission(self);
                continue;
            }
            if (cursor == self.type_demands.items.len) break;
            const demand = self.type_demands.items[cursor];
            cursor += 1;
            const formal_fact = self.out.builder.representation_facts.get(demand.owner).?.type_parameters.get(demand.parameter).?;
            const formal = self.values.by_fact.get(formal_fact).?;
            for (incoming[demand.owner.index()].items) |ordinal| {
                const call = &self.calls.items[ordinal];
                const actual = try self.values.add(self, self.values.typeOf(formal), false);
                try call.type_arguments.put(self.gpa, demand.parameter, self.values.rootFact(actual));
                const function_value = self.typing.call_index.functionValueOf(self.typing, call.expression);
                const normal = if (function_value == null) self.typing.call_index.callOf(self.typing, call.expression).? else null;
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
                var written: ?types_mod.TypeApplication.Argument = null;
                if (function_value) |_| {
                    if (authored_decl == authored_owner) if (self.program.ast.bracketTypes(call.expression)) |brackets| {
                        const refs = self.program.ast.typeArgs(brackets);
                        // This is already accepted FunctionValue syntax. No
                        // generic argument/default matcher runs here.
                        if (demand.parameter.ordinal < refs.len) written = .{ .reference = refs[demand.parameter.ordinal], .within = caller.decl, .origin = .supplied };
                    };
                } else if (self.typing.callTypeDefault(call.expression, authored_owner, demand.parameter.ordinal)) |source| {
                    written = .{ .reference = self.program.ast.declTypeParams(source.declaration)[source.ordinal].default, .within = source.declaration, .origin = .defaulted };
                } else if (normal.?.written_type_arguments and normal.?.target == .declared and normal.?.target.declared == authored_owner) {
                    const refs = self.program.ast.typeArgs(self.program.ast.bracketTypes(self.program.ast.call(call.expression).callee).?);
                    if (demand.parameter.ordinal < refs.len) written = .{ .reference = refs[demand.parameter.ordinal], .within = caller.decl, .origin = .supplied };
                }
                if (written) |argument| {
                    const pattern = try self.type_uses.read(self, argument.reference, argument.within, .ordinary, call.caller);
                    try self.values.seed(self, actual, pattern, call.caller);
                } else {
                    try self.type_uses.seedImplementationArgument(self, call.*, demand.parameter, actual);
                }
                try self.values.link(self, actual, formal, false);
            }
        }
    }
};

fn carriesArray(typing: *const Typing, ty: TypeId) bool {
    return switch (typing.get(ty)) {
        .array => true,
        .borrow => |borrow| carriesArray(typing, borrow.referent),
        else => false,
    };
}

fn componentReceivesRootRequest(typing: *const Typing, step: ComponentProjection, child: TypeId) bool {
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
    const Input = union(enum) { value: u32, type_parameter: RepresentationFacts.TypeParameterKey };
    const Port = struct { input: Input, path: []const ComponentProjection, fact: FactId, origin: OriginId };
    const Range = struct { start: usize, end: usize };
    const Output = struct { source: FactId, destination: FactId };
    const Call = struct { inputs: []const FactId = &.{}, outputs: std.ArrayList(Output) = .empty };

    gpa: std.mem.Allocator,
    flow: *RequestFlow,
    supports: Supports,
    roots: []SupportId = &.{},
    ports: std.ArrayList(Port) = .empty,
    by_body: []Range = &.{},
    calls: []Call = &.{},
    body_calls: []std.ArrayList(usize) = &.{},
    users: std.AutoHashMapUnmanaged(FactId, std.ArrayList(usize)) = .empty,
    nodes: std.ArrayList(FactId) = .empty,
    node_queued: []bool = &.{},
    node_cursor: usize = 0,
    pending: std.ArrayList(usize) = .empty,
    call_queued: []bool = &.{},
    call_cursor: usize = 0,
    updates: usize = 0,
    edge_visits: usize = 0,
    behavior_labels: std.AutoHashMapUnmanaged(InstanceId, []u8) = .empty,
    view_incoming: []usize = &.{},
    view_evaluator: ?*RequestViewEvaluator = null,
    view_context: InstanceId = .none,
    view_work: RequestViewEvaluator.Work = if (@import("builtin").is_test) .{} else {},

    fn init(flow: *RequestFlow) RequestSummaries {
        return .{ .gpa = flow.gpa, .flow = flow, .supports = Supports.init(flow.gpa) };
    }

    fn deinit(self: *RequestSummaries) void {
        var behavior_labels = self.behavior_labels.valueIterator();
        while (behavior_labels.next()) |label| self.gpa.free(label.*);
        self.behavior_labels.deinit(self.gpa);
        self.gpa.free(self.view_incoming);
        self.supports.deinit();
        self.gpa.free(self.roots);
        for (self.ports.items) |port| self.gpa.free(port.path);
        self.ports.deinit(self.gpa);
        self.gpa.free(self.by_body);
        for (self.calls) |*call| {
            self.gpa.free(call.inputs);
            call.outputs.deinit(self.gpa);
        }
        self.gpa.free(self.calls);
        for (self.body_calls) |*calls| calls.deinit(self.gpa);
        self.gpa.free(self.body_calls);
        var users = self.users.valueIterator();
        while (users.next()) |list| list.deinit(self.gpa);
        self.users.deinit(self.gpa);
        self.nodes.deinit(self.gpa);
        self.gpa.free(self.node_queued);
        self.pending.deinit(self.gpa);
        self.gpa.free(self.call_queued);
    }

    fn watch(self: *RequestSummaries, fact: FactId, call: usize) !void {
        const slot = try self.users.getOrPut(self.gpa, fact);
        if (!slot.found_existing) slot.value_ptr.* = .empty;
        try slot.value_ptr.append(self.gpa, call);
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
        if (std.meta.activeTag(a.input) != std.meta.activeTag(b.input)) return a.input == .value;
        return switch (a.input) {
            .value => |parameter| componentRequestLess({}, .{ .parameter = parameter, .path = a.path }, .{ .parameter = b.input.value, .path = b.path }),
            .type_parameter => |parameter| typeRequestLess({}, .{ .parameter = parameter, .path = a.path }, .{ .parameter = b.input.type_parameter, .path = b.path }),
        };
    }

    fn collectPorts(self: *RequestSummaries, input: Input, root: RequestValues.ValueId) !void {
        const values = &self.flow.values;
        const view = self.flow.out.pool.view();
        if (carriesArray(&view, values.typeOf(root))) try self.addPort(input, &.{}, values.rootFact(root));
        var walk = try RequestValues.Walk.init(self.gpa, values, root);
        defer walk.deinit();
        while (try walk.next()) |entry| {
            if (carriesArray(&view, values.typeOf(entry.value))) try self.addPort(input, entry.path, values.rootFact(entry.value));
        }
    }

    fn addPort(self: *RequestSummaries, input: Input, path: []const ComponentProjection, fact: FactId) !void {
        const owned = try self.gpa.dupe(ComponentProjection, path);
        errdefer self.gpa.free(owned);
        try self.ports.append(self.gpa, .{ .input = input, .path = owned, .fact = fact, .origin = @enumFromInt(@as(u32, @intCast(self.ports.items.len + 1))) });
    }

    fn actualFact(self: *const RequestSummaries, call: RequestFlow.Call, port: Port) FactId {
        const actual = switch (port.input) {
            .value => |parameter| call.arguments[parameter],
            .type_parameter => |parameter| call.type_arguments.get(parameter).?,
        };
        const root = self.flow.values.by_fact.get(actual).?;
        var value = root;
        for (port.path) |step| value = self.flow.values.nodes.items(.children)[value.index()].get(step) orelse
            @panic("compiler defect: closed call topology omitted a requested component");
        return self.flow.values.rootFact(value);
    }

    fn outputs(self: *RequestSummaries, target: *Call, source: FactId, destination: FactId) !void {
        const ValuePair = struct { source: RequestValues.ValueId, destination: RequestValues.ValueId };
        var pending: std.ArrayList(ValuePair) = .empty;
        defer pending.deinit(self.gpa);
        var seen: std.AutoHashMapUnmanaged(ValuePair, void) = .empty;
        defer seen.deinit(self.gpa);
        const values = &self.flow.values;
        const a = values.by_fact.get(source) orelse return;
        const b = values.by_fact.get(destination) orelse return;
        try pending.append(self.gpa, .{ .source = a, .destination = b });
        var cursor: usize = 0;
        while (cursor < pending.items.len) : (cursor += 1) {
            const pair = pending.items[cursor];
            const slot = try seen.getOrPut(self.gpa, pair);
            if (slot.found_existing) continue;
            try target.outputs.append(self.gpa, .{ .source = values.rootFact(pair.source), .destination = values.rootFact(pair.destination) });
            var children = values.nodes.items(.children)[pair.source.index()].iterator();
            while (children.next()) |entry| {
                const child = values.nodes.items(.children)[pair.destination.index()].get(entry.key_ptr.*) orelse
                    @panic("compiler defect: closed return topology omitted a component");
                try pending.append(self.gpa, .{ .source = entry.value_ptr.*, .destination = child });
            }
        }
    }

    fn prepare(self: *RequestSummaries, logical_count: usize) !void {
        const flow = self.flow;
        const builder = &flow.out.builder;
        self.view_incoming = try self.gpa.alloc(usize, logical_count);
        @memset(self.view_incoming, 0);
        for (flow.calls.items) |call| {
            // Function values bind compile-time arguments but have no runtime
            // actuals at this site. Their declared ABI input stays opaque.
            if (flow.typing.call_index.functionValueOf(flow.typing, call.expression) == null)
                self.view_incoming[call.logical.index()] += 1;
        }
        // Shape demand is bidirectional, while request modes stay local to
        // each logical body. Call substitution, below, composes those modes.
        for (flow.calls.items) |call| {
            const facts = builder.representation_facts.get(call.logical).?;
            for (facts.parameters.items, call.arguments) |formal_fact, actual_fact| {
                const formal = flow.values.by_fact.get(formal_fact).?;
                const actual = flow.values.by_fact.get(actual_fact) orelse try flow.values.attach(flow, actual_fact, flow.values.typeOf(formal));
                try flow.values.link(flow, actual, formal, false);
            }
            if (call.result) |result| if (facts.results.items.len != 0) {
                const formal = flow.values.by_fact.get(facts.results.items[0]).?;
                const actual = flow.values.by_fact.get(result).?;
                try flow.values.link(flow, formal, actual, false);
            };
            for (call.writebacks) |writeback| {
                const source = facts.writebacks.get(.{ .parameter = writeback.parameter, .component = .root }) orelse continue;
                const formal = flow.values.by_fact.get(source) orelse try flow.values.attach(flow, source, flow.values.typeOf(flow.values.by_fact.get(facts.parameters.items[writeback.parameter]).?));
                const actual = flow.values.by_fact.get(writeback.destination).?;
                try flow.values.link(flow, formal, actual, false);
            }
        }
        try flow.values.drain(flow);
        try flow.closeTypeInputs(logical_count);
        self.by_body = try self.gpa.alloc(Range, logical_count);
        self.body_calls = try self.gpa.alloc(std.ArrayList(usize), logical_count);
        @memset(self.body_calls, .empty);
        for (0..logical_count) |ordinal| {
            const start = self.ports.items.len;
            const facts = builder.representation_facts.get(.at(@intCast(ordinal))).?;
            for (facts.parameters.items, 0..) |fact, parameter| try self.collectPorts(.{ .value = @intCast(parameter) }, flow.values.by_fact.get(fact).?);
            var type_parameters = facts.type_parameters.iterator();
            while (type_parameters.next()) |entry| try self.collectPorts(.{ .type_parameter = entry.key_ptr.* }, flow.values.by_fact.get(entry.value_ptr.*).?);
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
            for (ports, inputs) |port, *actual| {
                actual.* = self.actualFact(call, port);
                try self.watch(actual.*, ordinal);
            }
            const target = builder.representation_facts.get(call.logical).?;
            if (call.result) |result| if (target.results.items.len != 0) try self.outputs(summary, target.results.items[0], result);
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
                if (self.users.get(fact)) |users| for (users.items) |call| try self.request(call);
            }
            if (self.call_cursor == self.pending.items.len) break;
            const ordinal = self.pending.items[self.call_cursor];
            self.call_cursor += 1;
            self.call_queued[ordinal] = false;
            const call = self.flow.calls.items[ordinal];
            const range = self.by_body[call.logical.index()];
            const ports = self.ports.items[range.start..range.end];
            const bindings = try self.gpa.alloc(Supports.Binding, ports.len);
            defer self.gpa.free(bindings);
            for (ports, self.calls[ordinal].inputs, bindings) |port, actual, *binding| binding.* = .{ .origin = port.origin, .value = self.roots[actual.index()] };
            var substitution = try Supports.Substitution.init(self.gpa, &self.supports, bindings);
            defer substitution.deinit();
            for (self.calls[ordinal].outputs.items) |output| try self.merge(output.destination, try substitution.apply(self.roots[output.source.index()]));
        }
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
        const view = self.flow.out.pool.view();
        if (Request == TypeRequest and carriesArray(&view, values.typeOf(root)) and try self.mode(substitution, values.rootFact(root))) {
            const owned = try self.gpa.alloc(ComponentProjection, 0);
            errdefer self.gpa.free(owned);
            try components.append(self.gpa, .{ .parameter = parameter, .path = owned });
        }
        var walk = try RequestValues.Walk.init(self.gpa, values, root);
        defer walk.deinit();
        while (try walk.next()) |entry| {
            if (carriesArray(&view, values.typeOf(entry.value)) and try self.mode(substitution, values.rootFact(entry.value))) {
                const owned = try self.gpa.dupe(ComponentProjection, entry.path);
                errdefer self.gpa.free(owned);
                try components.append(self.gpa, .{ .parameter = parameter, .path = owned });
            }
        }
    }

    fn instanceSubstitution(self: *RequestSummaries, logical: InstanceId, key: InstanceKey) !Supports.Substitution {
        const range = self.by_body[logical.index()];
        const ports = self.ports.items[range.start..range.end];
        const bindings = try self.gpa.alloc(Supports.Binding, ports.len);
        defer self.gpa.free(bindings);
        var component_cursor: usize = 0;
        var type_cursor: usize = 0;
        for (ports, bindings) |port, *binding| {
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
            };
            binding.* = .{ .origin = port.origin, .value = if (requested) try self.supports.input(.constant) else .empty };
        }
        return Supports.Substitution.init(self.gpa, &self.supports, bindings);
    }

    fn behaviorWord(self: *RequestSummaries, bytes: *std.ArrayList(u8), value: u32) !void {
        var word: [4]u8 = undefined;
        std.mem.writeInt(u32, &word, value, .little);
        try bytes.appendSlice(self.gpa, &word);
    }

    fn behaviorValue(self: *RequestSummaries, bytes: *std.ArrayList(u8), substitution: *Supports.Substitution, fact: FactId) !void {
        try bytes.append(self.gpa, @intFromBool(try self.mode(substitution, fact)));
    }

    fn behaviorOutput(self: *RequestSummaries, bytes: *std.ArrayList(u8), substitution: *Supports.Substitution, fact: FactId, seen: *std.AutoHashMapUnmanaged(RequestValueId, void)) !void {
        try self.behaviorValue(bytes, substitution, fact);
        const root = self.flow.values.by_fact.get(fact) orelse {
            try self.behaviorWord(bytes, std.math.maxInt(u32));
            try self.behaviorWord(bytes, 0);
            return;
        };
        // These are positions in the same logical body's immutable output
        // topology, not runtime origin equality or a serialized access word.
        try self.behaviorWord(bytes, @intFromEnum(root));
        var pending: std.ArrayList(RequestValueId) = .empty;
        defer pending.deinit(self.gpa);
        var selected: std.ArrayList(RequestValueId) = .empty;
        defer selected.deinit(self.gpa);
        try pending.append(self.gpa, root);
        while (pending.pop()) |value| {
            const entry = try seen.getOrPut(self.gpa, value);
            if (entry.found_existing) continue;
            try selected.append(self.gpa, value);
            var children = self.flow.values.nodes.items(.children)[value.index()].valueIterator();
            while (children.next()) |child| try pending.append(self.gpa, child.*);
        }
        std.mem.sort(RequestValueId, selected.items, {}, struct {
            fn less(_: void, a: RequestValueId, b: RequestValueId) bool {
                return @intFromEnum(a) < @intFromEnum(b);
            }
        }.less);
        try self.behaviorWord(bytes, std.math.cast(u32, selected.items.len) orelse return error.OutOfMemory);
        for (selected.items) |value| {
            try self.behaviorWord(bytes, @intFromEnum(value));
            try self.behaviorValue(bytes, substitution, self.flow.values.rootFact(value));
        }
    }

    /// Local labels are computed from settled symbolic summaries, before the
    /// source templates are released. All sites and demanded outputs/effects
    /// participate; unobserved incoming component paths do not define codegen.
    fn behaviorLabel(self: *RequestSummaries, template: *const RepresentationFacts.Facts, substitution: *Supports.Substitution) ![]u8 {
        const ModeSite = struct {
            expression: ExprId,
            schedule: ExprId = .none,
            exit: ExprId = .none,
            fact: FactId,
            fn less(_: void, a: @This(), b: @This()) bool {
                if (a.expression != b.expression) return @intFromEnum(a.expression) < @intFromEnum(b.expression);
                if (a.schedule != b.schedule) return @intFromEnum(a.schedule) < @intFromEnum(b.schedule);
                return @intFromEnum(a.exit) < @intFromEnum(b.exit);
            }
        };
        var bytes: std.ArrayList(u8) = .empty;
        errdefer bytes.deinit(self.gpa);
        // Shared return/writeback subgraphs are visited once for this label.
        var output_nodes: std.AutoHashMapUnmanaged(RequestValueId, void) = .empty;
        defer output_nodes.deinit(self.gpa);
        var sites: std.ArrayList(ModeSite) = .empty;
        defer sites.deinit(self.gpa);
        var expressions = template.expressions.iterator();
        while (expressions.next()) |entry| try sites.append(self.gpa, .{ .expression = entry.key_ptr.*, .fact = entry.value_ptr.* });
        var placed = template.placed_expressions.iterator();
        while (placed.next()) |entry| try sites.append(self.gpa, .{ .expression = entry.key_ptr.expression, .schedule = entry.key_ptr.placement.schedule, .exit = entry.key_ptr.placement.exit, .fact = entry.value_ptr.* });
        std.mem.sort(ModeSite, sites.items, {}, ModeSite.less);
        try self.behaviorWord(&bytes, std.math.cast(u32, sites.items.len) orelse return error.OutOfMemory);
        for (sites.items) |site| {
            try self.behaviorWord(&bytes, @intFromEnum(site.expression));
            try self.behaviorWord(&bytes, @intFromEnum(self.flow.program.ast.exprTag(site.expression)));
            try self.behaviorWord(&bytes, @intFromEnum(site.schedule));
            try self.behaviorWord(&bytes, @intFromEnum(site.exit));
            try self.behaviorValue(&bytes, substitution, site.fact);
        }
        try self.behaviorWord(&bytes, std.math.cast(u32, template.parameters.items.len) orelse return error.OutOfMemory);
        for (template.parameters.items) |fact| try self.behaviorValue(&bytes, substitution, fact);
        var type_keys: std.ArrayList(RepresentationFacts.TypeParameterKey) = .empty;
        defer type_keys.deinit(self.gpa);
        var type_parameters = template.type_parameters.keyIterator();
        while (type_parameters.next()) |key| try type_keys.append(self.gpa, key.*);
        std.mem.sort(RepresentationFacts.TypeParameterKey, type_keys.items, {}, struct {
            fn less(_: void, a: RepresentationFacts.TypeParameterKey, b: RepresentationFacts.TypeParameterKey) bool {
                if (a.owner != b.owner) return a.owner.index() < b.owner.index();
                return a.ordinal < b.ordinal;
            }
        }.less);
        try self.behaviorWord(&bytes, std.math.cast(u32, type_keys.items.len) orelse return error.OutOfMemory);
        for (type_keys.items) |key| {
            try self.behaviorWord(&bytes, @intFromEnum(key.owner));
            try self.behaviorWord(&bytes, key.ordinal);
            try self.behaviorValue(&bytes, substitution, template.type_parameters.get(key).?);
        }
        try self.behaviorWord(&bytes, std.math.cast(u32, template.results.items.len) orelse return error.OutOfMemory);
        for (template.results.items) |fact| try self.behaviorOutput(&bytes, substitution, fact, &output_nodes);
        var write_keys: std.ArrayList(RepresentationFacts.ParameterComponent) = .empty;
        defer write_keys.deinit(self.gpa);
        var writes = template.writebacks.keyIterator();
        while (writes.next()) |key| try write_keys.append(self.gpa, key.*);
        std.mem.sort(RepresentationFacts.ParameterComponent, write_keys.items, {}, struct {
            fn less(_: void, a: RepresentationFacts.ParameterComponent, b: RepresentationFacts.ParameterComponent) bool {
                if (a.parameter != b.parameter) return a.parameter < b.parameter;
                return @intFromEnum(a.component) < @intFromEnum(b.component);
            }
        }.less);
        try self.behaviorWord(&bytes, std.math.cast(u32, write_keys.items.len) orelse return error.OutOfMemory);
        for (write_keys.items) |key| {
            try self.behaviorWord(&bytes, key.parameter);
            try self.behaviorWord(&bytes, @intFromEnum(key.component));
            try self.behaviorOutput(&bytes, substitution, template.writebacks.get(key).?, &output_nodes);
        }
        return bytes.toOwnedSlice(self.gpa);
    }

    /// Only closed behaviors are compared. This quotient does not identify
    /// origins, alter request equations, or bound pre-closure shape expansion.
    fn behaviorBase(key: InstanceKey) InstanceKey {
        var reduced = key;
        reduced.component_requests = &.{};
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
            kind: enum { call, placed, reference, release },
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
            for (template.results.items) |fact| try facts.results.append(self.gpa, try self.concreteFact(&substitution, &graph, &ids, fact));
            var writes = template.writebacks.iterator();
            while (writes.next()) |entry| try facts.writebacks.put(self.gpa, entry.key_ptr.*, try self.concreteFact(&substitution, &graph, &ids, entry.value_ptr.*));
            facts.calls = try template.calls.clone(self.gpa);
            facts.placed_calls = try template.placed_calls.clone(self.gpa);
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
                    const view = flow.out.pool.view();
                    requested.* = carriesArray(&view, flow.values.typeOf(value)) and try self.mode(&substitution, argument);
                    any = any or requested.*;
                }
                target_key.representations = if (any) modes else &.{};
                var components: std.ArrayList(ComponentRequest) = .empty;
                defer {
                    for (components.items) |component| self.gpa.free(component.path);
                    components.deinit(self.gpa);
                }
                for (call.arguments, 0..) |argument, parameter| try self.collectSignature(ComponentRequest, &substitution, @as(u32, @intCast(parameter)), flow.values.by_fact.get(argument).?, &components);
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
                const target = try builder.intern(target_key, flow.program, &flow.out.pool);
                if (target.fresh) {
                    builder.request_contexts_created += 1;
                    try flow.logical_origins.put(self.gpa, target.id, call.logical);
                }
                if (call.placement) |site|
                    try facts.placed_calls.put(self.gpa, .{ .expression = call.expression, .placement = site }, target.id)
                else
                    try facts.calls.put(self.gpa, call.expression, target.id);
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
                const label = try self.behaviorLabel(templates[logical.index()], &substitution);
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
        builder.representation_graph.deinit();
        builder.representation_graph = graph;
    }
};

fn settleRepresentationRequests(gpa: std.mem.Allocator, program: *const ExpandedProgram, resolution: *const Resolution, typing: *const Typing, disposals: *const DisposalPlan, sink: *Sink, out: *Instantiation) !void {
    var flow: RequestFlow = .{ .gpa = gpa, .program = program, .resolution = resolution, .typing = typing, .disposals = disposals, .sink = sink, .out = out };
    defer flow.deinit();
    const logical_count = out.builder.instances.items.len;
    for (0..logical_count) |ordinal| try RequestBody.build(&flow, .at(@intCast(ordinal)));
    var summaries = RequestSummaries.init(&flow);
    defer summaries.deinit();
    try summaries.prepare(logical_count);
    try summaries.solve();
    try summaries.materialize(logical_count);
    const canonical = try summaries.closedBehaviors();
    defer gpa.free(canonical);
    try flow.publish(canonical);
    if (@import("builtin").is_test) {
        out.builder.request_work = .{
            .values = flow.values.nodes.len,
            .type_patterns = flow.type_uses.patterns.nodes.len,
            .normalized_type_uses = flow.type_uses.normalized.count(),
            .type_inputs = flow.type_demands.items.len,
            .view_nodes = flow.views.nodes.len,
            .view_queries = summaries.view_work.queries,
            .view_edges = summaries.view_work.edges,
            .view_seed_steps = summaries.view_work.seed_steps,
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
    flow: *RequestFlow,
    owner: InstanceId,
    facts: *RepresentationFacts.Facts,
    source: SourceBody,
    instance: types_mod.Instantiation,
    bindings: std.AutoHashMapUnmanaged(BindingId, Definition) = .empty,
    binding_patterns: std.AutoHashMapUnmanaged(BindingId, RequestPatterns.Id) = .empty,
    changes: std.ArrayList(Change) = .empty,
    loops: std.ArrayList(*Loop) = .empty,
    stamp: usize = 0,
    execution: ?*RequestExecution = null,
    placement: ?@import("../ownership/cfg.zig").Placement = null,
    unplaced_calls: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    placed_calls: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    alias_inputs: @import("../ownership/cfg.zig").OpRange = .{ .start = 0, .end = 0 },

    fn build(flow: *RequestFlow, owner: InstanceId) !void {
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
        defer body.changes.deinit(flow.gpa);
        defer body.loops.deinit(flow.gpa);
        defer body.unplaced_calls.deinit(flow.gpa);
        defer body.placed_calls.deinit(flow.gpa);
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
            const pattern = if (ordinal < written.len) try flow.type_uses.read(flow, written[ordinal].written, source.decl, .ordinary, owner) else .ordinary;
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
                    if (event.source != .none) try self.join(try self.expr(event.source), destination);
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
                        if (source != .none) try self.join(try self.expr(source), fact);
                        try self.define(binding, fact);
                    }
                },
                .returned => {
                    const source = operations.items(.source)[ordinal];
                    if (source != .none) try self.join(try self.expr(source), self.facts.results.items[0]);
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
                    const child = try self.flow.values.project(self.flow, self.flow.values.by_fact.get(destination).?, .{ .field = @enumFromInt(field) });
                    try self.join(try self.expr(operations.items(.source)[ordinal]), self.flow.values.rootFact(child));
                },
                .committed => {
                    const expression = operations.items(.expression)[ordinal];
                    if (self.flow.program.ast.exprTag(expression) == .call) {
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

    fn publishWritebacks(self: *RequestBody) !void {
        var exits = self.facts.writebacks.iterator();
        while (exits.next()) |exit| {
            const binding = self.source.inputBinding(exit.key_ptr.parameter);
            if (self.execution) |execution| {
                try self.join(try execution.read(binding), exit.value_ptr.*);
            } else if (self.bindings.get(binding)) |definition| try self.join(definition.fact, exit.value_ptr.*);
        }
    }

    fn block(self: *RequestBody, id: ExprId, result: FactId) !void {
        const ast = &self.flow.program.ast;
        const block_node = ast.blockOf(id);
        var locals: std.ArrayList(BindingId) = .empty;
        defer locals.deinit(self.flow.gpa);
        var continues = true;
        for (ast.blockStmts(block_node)) |statement| {
            const data = ast.stmtData(statement);
            if (data.init == .none) continue;
            const value = try self.expr(data.init);
            if (ast.stmtTag(statement) == .let_decl) {
                const binding = self.flow.resolution.bindingOf(statement);
                const pattern = try self.flow.type_uses.read(self.flow, data.annotation, self.source.decl, .ordinary, self.owner);
                const definition = try self.flow.createValue(try self.through(self.flow.typing.exprType(data.init)), false);
                try self.join(value, definition);
                try self.binding_patterns.put(self.flow.gpa, binding, pattern);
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
        const replacement = try flow.createValue(try self.through(flow.typing.bindingType(binding)), false);
        if (weak) {
            if (self.execution) |execution| {
                try self.join(try execution.read(binding), replacement);
            } else if (self.bindings.get(binding)) |previous| try self.join(previous.fact, replacement);
        }
        try self.join(source, replacement);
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
                const selected = flow.typing.fieldSelection(ast.exprMain(at)) orelse return;
                try path.append(flow.gpa, .{ .field = selected.field });
                at = ast.unaryOperand(at);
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
            try flow.values.linkBlocked(flow, parent, replacement, true, key);
            const child = try flow.values.project(flow, replacement, key);
            try flow.values.transport(flow, changed, child);
            changed = replacement;
        }
        try self.define(binding, flow.values.rootFact(changed));
    }

    /// Taking an address fixes a compile-time target but supplies no runtime
    /// argument facts. Ordinary virtual formals close only that target's type
    /// ports; a later opaque invocation keeps its existing ABI boundary.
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
        const writes = try flow.gpa.alloc(RequestFlow.Writeback, 0);
        // noteCall owns the run at entry, including append failure.
        handed_off = true;
        try flow.noteCall(.{ .caller = self.owner, .expression = id, .placement = self.placement, .logical = logical, .arguments = arguments, .result = null, .writebacks = writes });
    }

    fn expr(self: *RequestBody, id: ExprId) std.mem.Allocator.Error!FactId {
        const flow = self.flow;
        const ast = &flow.program.ast;
        if (id == .none) return flow.graph().add(false);
        if (self.expressionFact(id)) |known| return known;
        const ty = try self.through(flow.typing.exprType(id));
        const result = try flow.createValue(ty, false);
        try self.noteExpression(id, result);
        // Checking already classified a function address, including its
        // generic application syntax. Preserve runtime capture-source visits,
        // but never reinterpret written type arguments as array indices.
        if (flow.typing.call_index.functionValueOf(flow.typing, id)) |value| {
            if (ast.exprTag(id) == .lambda) try self.captureSources(id);
            if (value.target == .declared) try self.functionValue(id);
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
            .name_ref, .param_argument => try self.read(flow.resolution.targetOf(id), result),
            .block => try self.block(id, result),
            .call => try self.call(id, result, array),
            .add, .sub, .mul, .div, .rem, .logical_and, .logical_or, .eq, .ne, .lt, .le, .gt, .ge, .index => {
                const pair = ast.binary(id);
                const left = try self.expr(pair.lhs);
                const right = try self.expr(pair.rhs);
                if (ast.exprTag(id) == .index) {
                    const left_type = try self.through(flow.typing.exprType(pair.lhs));
                    if (flow.typing.call_index.projectionOf(flow.typing, id) == null and flow.out.pool.get(RequestValues.ordinaryType(flow, left_type)) == .array)
                        flow.views.select(result, left, .element)
                    else
                        flow.views.unsupported(result);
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
            .grouped, .negate, .not, .marked, .dereference, .copy_, .panic, .from_end, .try_ => {
                const value = try self.expr(ast.unaryOperand(id));
                try self.join(value, result);
            },
            .field => {
                const receiver = try self.expr(ast.unaryOperand(id));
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
                if (ast.structLiteralHead(id)) |written| try flow.seedWritten(result, written, self.source.decl, self.owner);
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

    fn captureSources(self: *RequestBody, id: ExprId) std.mem.Allocator.Error!void {
        const flow = self.flow;
        const root = self.expressionFact(id) orelse return;
        const value = flow.values.by_fact.get(root).?;
        const closure_type = RequestValues.ordinaryType(flow, flow.values.typeOf(value));
        const has_environment = flow.out.pool.get(closure_type) == .closure;
        for (flow.program.ast.lambda(id).captures, 0..) |captured, ordinal| {
            const source = try self.expr(captured.source);
            if (!has_environment) continue;
            const destination = try flow.values.project(flow, value, .{ .field = @enumFromInt(ordinal) });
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

    fn call(self: *RequestBody, id: ExprId, result: FactId, array: bool) !void {
        const flow = self.flow;
        const ast = &flow.program.ast;
        const node_call = ast.call(id);
        const normal = flow.typing.call_index.callOf(flow.typing, id) orelse {
            for (node_call.args) |argument| _ = try self.expr(argument);
            return;
        };
        if (normal.target.calleeIsValue()) _ = try self.expr(node_call.callee);
        var arguments: std.ArrayList(FactId) = .empty;
        defer arguments.deinit(flow.gpa);
        var writes: std.ArrayList(RequestFlow.Writeback) = .empty;
        defer writes.deinit(flow.gpa);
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
                try writes.append(flow.gpa, .{ .parameter = @intCast(ordinal), .destination = written });
                try self.writePlace(argument, written);
            }
        }
        // The shared certificate supplies the canonical operation identity.
        // Only request metadata crosses this summary: ordinary array typing,
        // ownership and runtime values continue through the existing pipeline.
        if (normal.target == .declared) {
            if (flow.typing.raw_accesses.array_masks.operationOf(normal.target.declared)) |operation| {
                const arity: usize = switch (operation) {
                    .eq, .lt, .le => 2,
                    .select => 3,
                };
                std.debug.assert(arguments.items.len == arity);
                for (arguments.items) |argument| try flow.graph().connect(argument, result);
            }
        }
        const logical = self.facts.calls.get(id) orelse return;
        if (self.placement != null)
            try self.placed_calls.put(flow.gpa, id, {})
        else
            try self.unplaced_calls.put(flow.gpa, id, {});
        const key = flow.out.builder.instances.items[logical.index()].key;
        const source = sourceBody(ast, flow.resolution, flow.typing, key) orelse return;
        if (source.body == .none) {
            if (self.placement) |site| try self.facts.placed_calls.put(flow.gpa, .{ .expression = id, .placement = site }, logical);
            if (array) try flow.seedWritten(result, ast.declReturnRef(source.decl), source.decl, self.owner);
            return;
        }
        if (source.captures.len != 0) {
            const closure_fact = try self.expr(node_call.callee);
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
            break :take .{ .caller = self.owner, .expression = id, .placement = self.placement, .logical = logical, .arguments = args, .result = result, .writebacks = writebacks };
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
                const statement = body.flow.resolution.stmtOf(binding);
                const pattern = if (statement != .none) try body.flow.type_uses.read(body.flow, body.flow.program.ast.stmtData(statement).annotation, body.source.decl, .ordinary, body.owner) else .ordinary;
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
    const Nominal = struct { declaration: DeclId, arguments: []const Id };
    const Node = struct {
        kind: enum { array, nominal, parameter, projection, admission, joined },
        requested: bool = false,
        element: Id = .ordinary,
        declaration: DeclId = .none,
        arguments: []const Id = &.{},
        parameter_key: RepresentationFacts.TypeParameterKey = .{ .owner = .none, .ordinal = 0 },
        projection: Projection = .{ .base = .ordinary, .ty = .poison, .step = .element },
        admission: Admission = .{ .context = @enumFromInt(0), .environment = .ordinary, .receiver = .ordinary, .state = @enumFromInt(0), .ordinal = 0 },
    };
    const NominalContext = struct {
        pub fn hash(_: @This(), key: Nominal) u64 {
            var h = std.hash.Wyhash.init(0);
            std.hash.autoHash(&h, key.declaration);
            h.update(std.mem.sliceAsBytes(key.arguments));
            return h.final();
        }
        pub fn eql(_: @This(), a: Nominal, b: Nominal) bool {
            return a.declaration == b.declaration and std.mem.eql(Id, a.arguments, b.arguments);
        }
    };
    nodes: std.MultiArrayList(Node) = .empty,
    arrays: std.AutoHashMapUnmanaged(Array, Id) = .empty,
    projections: std.AutoHashMapUnmanaged(Projection, Id) = .empty,
    admissions: std.AutoHashMapUnmanaged(Admission, Id) = .empty,
    joins: std.HashMapUnmanaged(Nominal, Id, NominalContext, std.hash_map.default_max_load_percentage) = .empty,
    parameters: std.AutoHashMapUnmanaged(RepresentationFacts.TypeParameterKey, Id) = .empty,
    nominals: std.HashMapUnmanaged(Nominal, Id, NominalContext, std.hash_map.default_max_load_percentage) = .empty,

    fn deinit(self: *RequestPatterns, gpa: std.mem.Allocator) void {
        for (self.nodes.items(.arguments)) |arguments| if (arguments.len != 0) gpa.free(arguments);
        self.nodes.deinit(gpa);
        self.arrays.deinit(gpa);
        self.projections.deinit(gpa);
        self.admissions.deinit(gpa);
        self.joins.deinit(gpa);
        self.parameters.deinit(gpa);
        self.nominals.deinit(gpa);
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
        const key: Nominal = .{ .declaration = declaration, .arguments = arguments };
        const entry = try self.nominals.getOrPut(gpa, key);
        if (entry.found_existing) return entry.value_ptr.*;
        errdefer _ = self.nominals.remove(key);
        const owned = try gpa.dupe(Id, arguments);
        errdefer gpa.free(owned);
        const id: Id = @enumFromInt(self.nodes.len + 1);
        try self.nodes.append(gpa, .{ .kind = .nominal, .declaration = declaration, .arguments = owned });
        entry.key_ptr.arguments = owned;
        entry.value_ptr.* = id;
        return id;
    }
};

/// Pass-local template-origin queries. A returned view is consumed before the
/// next query; no origin table is keyed by a function or the whole program.
const ImplementationOriginCache = struct {
    entries: std.AutoHashMapUnmanaged(types_mod.ImplementationId, types_mod.ImplementationParameters) = .empty,
    builds: if (@import("builtin").is_test) usize else void = if (@import("builtin").is_test) 0 else {},

    fn deinit(self: *ImplementationOriginCache, gpa: std.mem.Allocator) void {
        var values = self.entries.valueIterator();
        while (values.next()) |value| value.deinit(gpa);
        self.entries.deinit(gpa);
    }

    fn get(self: *ImplementationOriginCache, gpa: std.mem.Allocator, pool: anytype, rows: []const types_mod.Implementation, id: types_mod.ImplementationId) !*const types_mod.ImplementationParameters {
        const entry = try self.entries.getOrPut(gpa, id);
        if (entry.found_existing) return entry.value_ptr;
        errdefer _ = self.entries.remove(id);
        entry.value_ptr.* = try types_mod.ImplementationParameters.init(gpa, pool, rows[id.index()]);
        if (@import("builtin").is_test) self.builds += 1;
        return entry.value_ptr;
    }
};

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
    const Frame = struct {
        written: node.TypeRef,
        within: DeclId,
        environment: Id,
        secondary: Id = .ordinary,
        logical: RequestLogicalScopes.Id = .none,
        action: enum { enter, array, product, application, associated, implementing_scope, alias } = .enter,
        start: usize = 0,
        declaration: DeclId = .none,
        alias: bool = false,
        auxiliary_start: usize = 0,
        implementing_binding: ?ImplementingTraitBinding = null,
        implementing_scope: ?TraitScope = null,
    };
    patterns: RequestPatterns = .{},
    logical_scopes: RequestLogicalScopes = .{},
    body_scopes: std.AutoHashMapUnmanaged(InstanceId, RequestLogicalScopes.Id) = .empty,
    implementation_origins: ImplementationOriginCache = .{},
    normalized: std.AutoHashMapUnmanaged(Query, Id) = .empty,
    admission_values: std.AutoHashMapUnmanaged(RequestPatterns.Admission, RequestValueId) = .empty,
    pending_admissions: std.ArrayList(RequestPatterns.Admission) = .empty,
    admission_cursor: usize = 0,
    admission_environments: std.AutoHashMapUnmanaged(AdmissionEnvironment, Scope) = .empty,
    implementing_traits: std.AutoHashMapUnmanaged(ImplementingTraitEnvironment, Scope) = .empty,
    call_trait_arguments: std.AutoHashMapUnmanaged(CallTraitArgument, Id) = .empty,

    fn deinit(self: *RequestTypeUses, gpa: std.mem.Allocator) void {
        self.patterns.deinit(gpa);
        self.logical_scopes.deinit(gpa);
        self.body_scopes.deinit(gpa);
        self.implementation_origins.deinit(gpa);
        self.normalized.deinit(gpa);
        self.admission_values.deinit(gpa);
        self.pending_admissions.deinit(gpa);
        self.admission_environments.deinit(gpa);
        self.implementing_traits.deinit(gpa);
        self.call_trait_arguments.deinit(gpa);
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
        const source_expression = if (flow.typing.call_index.functionValueOf(flow.typing, call.expression) != null) call.expression else ast.call(call.expression).callee;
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
        const normal = flow.typing.call_index.callOf(flow.typing, call.expression) orelse return .ordinary;
        if (normal.trait_bound_admissions.len == 0) return .ordinary;
        std.debug.assert(ordinal < record.args.len);
        const outer: Scope = .{ .environment = .ordinary, .logical = try self.bodyScope(flow, call.caller) };
        const key: CallTraitArgument = .{ .caller = call.caller, .expression = call.expression, .placement = call.placement, .ordinal = ordinal, .scope = outer, .receiver = receiver, .receiver_type = receiver_type };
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
        const function_value = flow.typing.call_index.functionValueOf(flow.typing, call.expression);
        const record = (if (function_value) |value| value.implementation else flow.typing.call_index.callOf(flow.typing, call.expression).?.selection.implementation) orelse return;
        const logical = try self.bodyScope(flow, call.caller);
        const receiver_type = try self.resolveType(flow, logical, record.self_ty);
        const source_expression = if (function_value != null) call.expression else ast.call(call.expression).callee;
        const callee = typecheck.postfixSelection(ast, source_expression);
        const postfix = function_value == null and typecheck.isPostfixCallee(ast, flow.resolution, callee);
        const receiver = if (postfix) Id.ordinary else try self.staticReceiverPattern(flow, call);
        const parameters = typecheck.bodyParametersOf(ast, flow.resolution, flow.typing, target.decl);
        if (parameters.provided) {
            if (parameter.owner == parameters.owner and parameter.ordinal < record.args.len) {
                const pattern = try self.callTraitArgument(flow, call, record, parameter.ordinal, receiver, receiver_type);
                try flow.values.seed(flow, actual, pattern, call.caller);
            } else if (parameter.owner == target.decl and parameter.ordinal == ast.declTypeParams(target.decl).len) {
                if (postfix) {
                    std.debug.assert(call.arguments.len != 0);
                    try flow.values.transport(flow, flow.values.by_fact.get(call.arguments[0]).?, actual);
                } else try flow.values.seed(flow, actual, receiver, call.caller);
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
            } else try flow.values.seed(flow, actual, receiver, call.caller);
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
            .argument => |ordinal| try self.callTraitArgument(flow, call, record, ordinal, receiver, receiver_type),
        };
        const base_type = switch (origin.root) {
            .receiver => receiver_type,
            .argument => |ordinal| try self.resolveType(flow, logical, record.args[ordinal]),
        };
        const pattern = try self.projectImplementationPattern(flow, base_type, base_pattern, path);
        try flow.values.seed(flow, actual, pattern, call.caller);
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

    fn patternParameter(self: *RequestTypeUses, environment: Id, key: RepresentationFacts.TypeParameterKey) ?Id {
        if (environment == .ordinary) return null;
        const at = @intFromEnum(environment) - 1;
        if (self.patterns.nodes.items(.declaration)[at] != key.owner) return null;
        const arguments = self.patterns.nodes.items(.arguments)[at];
        return if (key.ordinal < arguments.len) arguments[key.ordinal] else null;
    }

    fn read(self: *RequestTypeUses, flow: *RequestFlow, written: node.TypeRef, within: DeclId, environment: Id, context: InstanceId) !Id {
        if (!written.wasWritten()) return .ordinary;
        return self.readWithin(flow, written, within, .{ .environment = environment, .logical = try self.bodyScope(flow, context) }, context);
    }

    fn readWithin(self: *RequestTypeUses, flow: *RequestFlow, written: node.TypeRef, within: DeclId, scope: Scope, context: InstanceId) !Id {
        if (!written.wasWritten()) return .ordinary;
        const ast = &flow.program.ast;
        var pending: std.ArrayList(Frame) = .empty;
        defer pending.deinit(flow.gpa);
        var results: std.ArrayList(Id) = .empty;
        defer results.deinit(flow.gpa);
        try pending.append(flow.gpa, .{ .written = written, .within = within, .environment = scope.environment, .secondary = scope.secondary, .logical = scope.logical });
        while (pending.pop()) |frame| {
            const ref = frame.written;
            const query: Query = .{ .at = ref.at, .within = frame.within, .environment = frame.environment, .secondary = frame.secondary, .logical = frame.logical, .context = context };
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
                            const value = self.patternParameter(frame.environment, key) orelse
                                self.patternParameter(frame.secondary, key) orelse
                                try self.patterns.parameter(flow.gpa, key);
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
                        const value = if (binding != .none and flow.resolution.kindOf(binding) == .declared_type)
                            try self.patterns.nominal(flow.gpa, flow.resolution.declaredBy(binding), &.{})
                        else
                            Id.ordinary;
                        try self.normalized.put(flow.gpa, query, value);
                        try results.append(flow.gpa, value);
                        continue;
                    },
                    .length_argument, .callable => {
                        try self.normalized.put(flow.gpa, query, .ordinary);
                        try results.append(flow.gpa, .ordinary);
                        continue;
                    },
                }
            }
            const value = switch (frame.action) {
                .enter => unreachable,
                .alias => results.pop().?,
                .array => try self.patterns.array(flow.gpa, ref.simd, results.items[frame.start]),
                .product => try self.patterns.nominal(flow.gpa, .none, results.items[frame.start..]),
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
                    const environment_id = try self.patterns.nominal(flow.gpa, frame.declaration, results.items[frame.start..]);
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
            if (frame.action == .array or frame.action == .product) results.shrinkRetainingCapacity(frame.start);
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
    const Seed = struct { pattern: RequestPatterns.Id, context: InstanceId };
    const Node = struct {
        ty: TypeId,
        fact: RepresentationFacts.FactId,
        ancestry: ProjectionAncestry.Root = .empty,
        children: std.AutoHashMapUnmanaged(Key, ValueId) = .empty,
        edges: std.ArrayList(u32) = .empty,
        seeds: std.ArrayList(Seed) = .empty,
    };
    const Edge = struct { source: ValueId, destination: ValueId, modes: bool, blocked: ?Key };
    const Projection = struct { value: ValueId, key: Key };
    by_fact: std.AutoHashMapUnmanaged(RepresentationFacts.FactId, ValueId) = .empty,
    nodes: std.MultiArrayList(Node) = .empty,
    edges: std.ArrayList(Edge) = .empty,
    edge_index: std.AutoHashMapUnmanaged(Edge, void) = .empty,
    pending: std.ArrayList(Projection) = .empty,
    cursor: usize = 0,
    ancestry: ?ProjectionAncestry = null,

    fn deinit(self: *RequestValues, gpa: std.mem.Allocator) void {
        if (self.ancestry) |*ancestry| ancestry.deinit();
        for (self.nodes.items(.children)) |*children| children.deinit(gpa);
        for (self.nodes.items(.edges)) |*edges| edges.deinit(gpa);
        for (self.nodes.items(.seeds)) |*seeds| seeds.deinit(gpa);
        self.by_fact.deinit(gpa);
        self.nodes.deinit(gpa);
        self.edges.deinit(gpa);
        self.edge_index.deinit(gpa);
        self.pending.deinit(gpa);
    }

    /// One projection walk shared by input-port and concrete-key collection.
    /// Only ancestors are excluded: the same value reached through sibling
    /// paths still carries independent positional request provenance.
    const Walk = struct {
        const Frame = struct { value: ValueId, children: std.AutoHashMapUnmanaged(Key, ValueId).Iterator };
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
            try self.frames.append(gpa, .{ .value = root, .children = values.nodes.items(.children)[root.index()].iterator() });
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
                    try self.frames.append(self.gpa, .{ .value = child, .children = self.values.nodes.items(.children)[child.index()].iterator() });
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
        while (flow.out.pool.get(current) == .borrow) current = flow.out.pool.get(current).borrow.referent;
        return current;
    }

    fn elementType(flow: *RequestFlow, ty: TypeId) ?TypeId {
        const view = flow.out.pool.view();
        if (view.get(ty) == .array) return view.get(ty).array.element;
        if (view.ownedParts(ty).stored) |stored| return stored;
        const declaration = view.declOfType(ty) orelse return null;
        // Role identity belongs to checked semantic metadata. The open
        // pool's view carries only the subset needed for layout/ownership.
        if (declaration != flow.typing.raw_accesses.slice and declaration != flow.typing.raw_accesses.view) return null;
        return view.argsOf(view.instanceOf(ty).?)[0];
    }

    fn add(self: *RequestValues, flow: *RequestFlow, ty: TypeId, request: bool) !ValueId {
        const view = flow.out.pool.view();
        return self.attach(flow, try flow.graph().add(request and carriesArray(&view, ty)), ty);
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
        if (pattern == .ordinary) return;
        const supplied: Seed = .{ .pattern = pattern, .context = context };
        try flow.views.seed(flow.gpa, self.rootFact(value), supplied);
        for (self.nodes.items(.seeds)[value.index()].items) |known| if (std.meta.eql(known, supplied)) return;
        try self.nodes.items(.seeds)[value.index()].append(flow.gpa, supplied);
        const patterns = &flow.type_uses.patterns;
        const index = @intFromEnum(pattern) - 1;
        switch (patterns.nodes.items(.kind)[index]) {
            .array => if (patterns.nodes.items(.requested)[index]) {
                try flow.graph().connect(try flow.graph().add(true), self.rootFact(value));
            },
            .nominal => {},
            .joined => {
                // Copy the owned run: recursive seeding may grow the pattern
                // interner, but never changes this immutable argument slice.
                const inputs = patterns.nodes.items(.arguments)[index];
                for (inputs) |input| try self.seed(flow, value, input, context);
            },
            .admission => {
                const key = patterns.nodes.items(.admission)[index];
                std.debug.assert(key.context == context);
                const input = try flow.type_uses.admissionValue(flow, key, self.typeOf(value));
                try self.transport(flow, input, value);
            },
            .projection => {
                const projection = patterns.nodes.items(.projection)[index];
                const key = flow.out.builder.instances.items[context.index()].key;
                const source = sourceBody(&flow.program.ast, flow.resolution, flow.typing, key).?;
                const parameters = typecheck.bodyParametersOf(&flow.program.ast, flow.resolution, flow.typing, source.decl);
                const instance = try parameters.instantiation(flow.gpa, key.body, source.decl, key.args, key.self_ty, key.impl_args);
                defer flow.gpa.free(instance.args);
                const parent = try self.add(flow, try instance.through(&flow.out.pool, projection.ty), false);
                try self.seed(flow, parent, projection.base, context);
                const child = try self.project(flow, parent, projection.step);
                try self.transport(flow, child, value);
            },
            .parameter => {
                const input = try flow.typeInput(context, patterns.nodes.items(.parameter_key)[index], self.typeOf(value));
                try self.transport(flow, input, value);
            },
        }
        var children = self.nodes.items(.children)[value.index()].keyIterator();
        while (children.next()) |key| try self.pending.append(flow.gpa, .{ .value = value, .key = key.* });
    }

    fn seedChild(self: *RequestValues, flow: *RequestFlow, value: ValueId, child: ValueId, key: Key) !void {
        const count = self.nodes.items(.seeds)[value.index()].items.len;
        for (0..count) |ordinal| {
            const supplied = self.nodes.items(.seeds)[value.index()].items[ordinal];
            const pattern = try childPattern(flow, self.typeOf(value), supplied, key) orelse continue;
            try self.seed(flow, child, pattern, supplied.context);
        }
    }

    fn childPattern(flow: *RequestFlow, parent_ty: TypeId, supplied: Seed, key: Key) !?RequestPatterns.Id {
        if (supplied.pattern == .ordinary) return .ordinary;
        const index = @intFromEnum(supplied.pattern) - 1;
        const patterns = &flow.type_uses.patterns;
        return switch (patterns.nodes.items(.kind)[index]) {
            .parameter, .projection, .admission, .joined => return null,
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
                    const arguments = patterns.nodes.items(.arguments)[index];
                    break :nominal if (key.field.index() < arguments.len) arguments[key.field.index()] else .ordinary;
                }
                const fields = flow.program.ast.declFields(declaration);
                if (key.field.index() >= fields.len) break :nominal .ordinary;
                const parent_type = ordinaryType(flow, parent_ty);
                const view = flow.out.pool.view();
                std.debug.assert(view.declOfType(parent_type) == declaration);
                const arguments = if (view.instanceOf(parent_type)) |actual| view.argsOf(actual) else empty: {
                    std.debug.assert(flow.program.ast.declTypeParams(declaration).len == 0);
                    break :empty &.{};
                };
                const logical = try flow.type_uses.logical_scopes.intern(flow.gpa, .{ .decl = declaration, .args = arguments, .self_ty = parent_type });
                break :nominal try flow.type_uses.readWithin(flow, fields[key.field.index()].written, declaration, .{ .environment = supplied.pattern, .logical = logical }, supplied.context);
            },
        };
    }

    fn project(self: *RequestValues, flow: *RequestFlow, value: ValueId, key: Key) !ValueId {
        if (self.nodes.items(.children)[value.index()].get(key)) |known| return known;
        const parent_type = ordinaryType(flow, self.typeOf(value));
        const view = flow.out.pool.view();
        const child_type = switch (key) {
            .field => |ordinal| view.fieldType(parent_type, ordinal.index()),
            .element => elementType(flow, parent_type) orelse @panic("compiler defect: element projection has no checked element"),
            .type_argument => |ordinal| view.argsOf(view.instanceOf(parent_type).?)[ordinal],
        };
        // Recursive referent paths are regular states: repeat a nominal type
        // plus incoming projection through an ancestor backreference. Sibling
        // fields and distinct value roots never share state by TypeId alone.
        if (self.ancestry == null) self.ancestry = ProjectionAncestry.init(flow.gpa);
        const ancestry = &self.ancestry.?;
        const root = self.nodes.items(.ancestry)[value.index()];
        const state: ProjectionAncestry.Key = .{ .ty = ordinaryType(flow, child_type), .incoming = key };
        const repeated = ancestry.find(root, state);
        const child = if (repeated) |known| known else fresh: {
            const made = try self.add(flow, child_type, false);
            self.nodes.items(.ancestry)[made.index()] = try ancestry.extend(root, state, made);
            break :fresh made;
        };
        try self.nodes.items(.children)[value.index()].put(flow.gpa, key, child);
        try self.seedChild(flow, value, child, key);
        // Associated selection can intern substituted types while seeding.
        // Keep the TypeId and reacquire the immutable pool view afterwards.
        const after_seed = flow.out.pool.view();
        if (componentReceivesRootRequest(&after_seed, key, child_type))
            try flow.graph().connect(self.rootFact(value), self.rootFact(child));
        try self.pending.append(flow.gpa, .{ .value = value, .key = key });
        return child;
    }

    fn transport(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId) !void {
        return self.link(flow, source, destination, true);
    }

    fn link(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId, modes: bool) !void {
        return self.linkBlocked(flow, source, destination, modes, null);
    }

    fn linkBlocked(self: *RequestValues, flow: *RequestFlow, source: ValueId, destination: ValueId, modes: bool, blocked: ?Key) !void {
        if (source == destination) return;
        // Never compare or coerce record representations structurally.
        if (ordinaryType(flow, self.typeOf(source)) != ordinaryType(flow, self.typeOf(destination))) return;
        switch (flow.out.pool.get(ordinaryType(flow, self.typeOf(source)))) {
            .array, .struct_, .closure => {},
            else => return,
        }
        const edge: Edge = .{ .source = source, .destination = destination, .modes = modes, .blocked = blocked };
        const seen = try self.edge_index.getOrPut(flow.gpa, edge);
        if (seen.found_existing) return;
        const index: u32 = @intCast(self.edges.items.len);
        try self.edges.append(flow.gpa, edge);
        try self.nodes.items(.edges)[source.index()].append(flow.gpa, index);
        try self.nodes.items(.edges)[destination.index()].append(flow.gpa, index);
        if (modes) try flow.graph().connect(self.rootFact(source), self.rootFact(destination));
        var from = self.nodes.items(.children)[source.index()].keyIterator();
        while (from.next()) |key| try self.pending.append(flow.gpa, .{ .value = source, .key = key.* });
        var to = self.nodes.items(.children)[destination.index()].keyIterator();
        while (to.next()) |key| try self.pending.append(flow.gpa, .{ .value = destination, .key = key.* });
    }

    fn drain(self: *RequestValues, flow: *RequestFlow) !void {
        while (self.cursor < self.pending.items.len) : (self.cursor += 1) {
            const projection = self.pending.items[self.cursor];
            const child = self.nodes.items(.children)[projection.value.index()].get(projection.key).?;
            try self.seedChild(flow, projection.value, child, projection.key);
            const count = self.nodes.items(.edges)[projection.value.index()].items.len;
            var incident: usize = 0;
            while (incident < count) : (incident += 1) {
                // Recursive regular paths can add an incident transport while
                // processing this node. Reacquire the indexed item after each
                // insertion rather than borrowing a reallocatable list.
                const index = self.nodes.items(.edges)[projection.value.index()].items[incident];
                const edge = self.edges.items[index];
                if (edge.blocked) |blocked| if (std.meta.eql(blocked, projection.key)) continue;
                if (edge.source == projection.value) {
                    const other = try self.project(flow, edge.destination, projection.key);
                    try self.link(flow, child, other, edge.modes);
                } else {
                    const other = try self.project(flow, edge.source, projection.key);
                    try self.link(flow, other, child, edge.modes);
                }
            }
        }
    }
};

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
    for (0..depth) |ordinal| try values.nodes.items(.children)[ordinal].put(gpa, .{ .field = @enumFromInt(@as(u32, @intCast(ordinal))) }, @enumFromInt(@as(u32, @intCast(ordinal + 1))));
    // A regular recursive backreference must stop at the active path only.
    try values.nodes.items(.children)[depth].put(gpa, .{ .field = @enumFromInt(9999) }, @enumFromInt(0));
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
    values.nodes.items(.children)[0].clearRetainingCapacity();
    try values.nodes.items(.children)[0].put(gpa, .{ .field = @enumFromInt(1) }, @enumFromInt(depth));
    try values.nodes.items(.children)[0].put(gpa, .{ .field = @enumFromInt(2) }, @enumFromInt(depth));
    var siblings = try RequestValues.Walk.init(gpa, &values, @enumFromInt(0));
    defer siblings.deinit();
    seen = 0;
    while (try siblings.next()) |entry| {
        try testing.expectEqual(@as(usize, 1), entry.path.len);
        seen += 1;
    }
    try testing.expectEqual(@as(usize, 2), seen);
}

fn componentWalkAllocationFailure(gpa: std.mem.Allocator) !void {
    var values: RequestValues = .{};
    defer values.deinit(testing.allocator);
    for (0..3) |ordinal| try values.nodes.append(testing.allocator, .{ .ty = .unit, .fact = @enumFromInt(@as(u32, @intCast(ordinal))) });
    try values.nodes.items(.children)[0].put(testing.allocator, .{ .field = @enumFromInt(0) }, @enumFromInt(1));
    try values.nodes.items(.children)[1].put(testing.allocator, .{ .field = @enumFromInt(1) }, @enumFromInt(2));
    try values.nodes.items(.children)[2].put(testing.allocator, .{ .field = @enumFromInt(2) }, @enumFromInt(0));
    var walk = try RequestValues.Walk.init(gpa, &values, @enumFromInt(0));
    defer walk.deinit();
    var count: usize = 0;
    while (try walk.next()) |_| count += 1;
    try testing.expectEqual(@as(usize, 2), count);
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

fn typeRequestPathAllocationFailure(gpa: std.mem.Allocator) !void {
    var path = [_]ComponentProjection{ .{ .field = @enumFromInt(0) }, .element };
    const source = [_]TypeRequest{.{ .parameter = .{ .owner = .at(2), .ordinal = 0 }, .path = &path }};
    const copied = try copyTypeRequests(gpa, &source);
    defer freeTypeRequests(gpa, copied);
    path[0] = .element;
    try std.testing.expect(copied[0].path[0] == .field);
    try std.testing.expectEqual(@as(usize, 2), copied[0].path.len);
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
                flow.publish(canonical) catch |err| {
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

fn associatedAdmissionOwnership(backing: std.mem.Allocator) !void {
    var counted = std.testing.FailingAllocator.init(backing, .{});
    const gpa = counted.allocator();
    var out: Instantiation = .{ .builder = TableBuilder.init(gpa), .pool = try Typing.Builder.init(gpa) };
    defer out.deinit();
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

test "simd associated admission ports retain identity and reuse parent environments" {
    try associatedAdmissionOwnership(std.testing.allocator);
}

test "simd associated admission ports release owned joins and maps on allocation failure" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, associatedAdmissionOwnership, .{});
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

test "simd associated logical scopes keep lexical owners positions and Self flat" {
    try associatedLogicalScopeOwnership(std.testing.allocator);
}

test "simd associated logical scope allocation failures release both owned argument runs" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, associatedLogicalScopeOwnership, .{});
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
    const ViewKind = enum { unknown, unsupported, ordinary, input, forward, product, selected, borrowed };
    const Node = struct {
        owner: InstanceId,
        ty: TypeId,
        kind: ViewKind = .unknown,
        numeric_operation: bool = false,
        parameter: u32 = 0,
        origin: ?Origin = null,
        parent: ?Id = null,
        projection: ComponentProjection = .element,
        sources: std.ArrayList(Id) = .empty,
        fields: std.AutoHashMapUnmanaged(ComponentProjection, Id) = .empty,
        seeds: std.ArrayList(RequestValues.Seed) = .empty,
    };
    const ProjectionKey = struct { parent: Id, step: ComponentProjection };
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

    fn projected(self: *@This(), gpa: std.mem.Allocator, parent: Id, step: ComponentProjection, ty: TypeId) !Id {
        const key: ProjectionKey = .{ .parent = parent, .step = step };
        if (self.projections.get(key)) |known| {
            std.debug.assert(self.nodes.items(.ty)[known.index()] == ty);
            return known;
        }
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
        const id: Id = @enumFromInt(std.math.cast(u32, self.nodes.len) orelse return error.OutOfMemory);
        try self.nodes.append(gpa, .{ .owner = owner, .ty = ty, .kind = .forward, .sources = sources });
        return id;
    }

    // Only authored expression/definition/effect facts are registered here.
    // Legacy RequestValues.project synthetic children must never become view
    // identities: that graph already contains the unresolved ancestor alias.
    fn register(self: *@This(), gpa: std.mem.Allocator, fact: RepresentationFacts.FactId, owner: InstanceId, ty: TypeId) !Id {
        if (self.by_fact.get(fact)) |known| return known;
        const id: Id = @enumFromInt(std.math.cast(u32, self.nodes.len) orelse return error.OutOfMemory);
        try self.nodes.append(gpa, .{ .owner = owner, .ty = ty });
        errdefer _ = self.nodes.pop();
        try self.by_fact.put(gpa, fact, id);
        return id;
    }

    fn unsupported(self: *@This(), fact: RepresentationFacts.FactId) void {
        const id = self.by_fact.get(fact) orelse return;
        std.debug.assert(self.nodes.items(.kind)[id.index()] == .unknown);
        self.nodes.items(.kind)[id.index()] = .unsupported;
    }

    fn operation(self: *@This(), fact: RepresentationFacts.FactId) void {
        const id = self.by_fact.get(fact) orelse return;
        self.nodes.items(.numeric_operation)[id.index()] = true;
    }

    fn ordinary(self: *@This(), fact: RepresentationFacts.FactId) void {
        const id = self.by_fact.get(fact) orelse return;
        std.debug.assert(self.nodes.items(.kind)[id.index()] == .unknown);
        self.nodes.items(.kind)[id.index()] = .ordinary;
    }

    fn input(self: *@This(), fact: RepresentationFacts.FactId, parameter: u32) void {
        const id = self.by_fact.get(fact).?;
        std.debug.assert(self.nodes.items(.kind)[id.index()] == .unknown);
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
        const kind = self.nodes.items(.kind)[to.index()];
        if (kind == .unknown) self.nodes.items(.kind)[to.index()] = .forward;
        // A source-specific product/selector/borrow equation owns its transfer
        // semantics; no legacy synthetic-child edge is added to that equation.
        if (self.nodes.items(.kind)[to.index()] != .forward) return;
        try self.nodes.items(.sources)[to.index()].append(gpa, from);
    }

    fn select(self: *@This(), destination: RepresentationFacts.FactId, parent: RepresentationFacts.FactId, step: ComponentProjection) void {
        const to = self.by_fact.get(destination) orelse return;
        const from = self.by_fact.get(parent) orelse return;
        std.debug.assert(self.nodes.items(.kind)[to.index()] == .unknown);
        self.nodes.items(.kind)[to.index()] = .selected;
        self.nodes.items(.parent)[to.index()] = from;
        self.nodes.items(.projection)[to.index()] = step;
    }

    fn borrowTarget(self: *@This(), gpa: std.mem.Allocator, destination: RepresentationFacts.FactId, source_view: RepresentationFacts.FactId, checked_target: ?Id, origin: ?Origin) !void {
        const to = self.by_fact.get(destination) orelse return;
        const view = self.by_fact.get(source_view) orelse return;
        std.debug.assert(self.nodes.items(.kind)[to.index()] == .unknown);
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
        self.nodes.items(.kind)[id.index()] = .product;
    }

    fn field(self: *@This(), gpa: std.mem.Allocator, product_fact: RepresentationFacts.FactId, step: ComponentProjection, source: RepresentationFacts.FactId) !void {
        const parent = self.by_fact.get(product_fact) orelse return;
        const child = self.by_fact.get(source) orelse return;
        std.debug.assert(self.nodes.items(.kind)[parent.index()] == .product);
        // The caller supplies the existing checked ordinal/projection. No field
        // lookup, nominal matching, or type inference is performed here.
        try self.nodes.items(.fields)[parent.index()].put(gpa, step, child);
    }

    fn seed(self: *@This(), gpa: std.mem.Allocator, fact: RepresentationFacts.FactId, supplied: RequestValues.Seed) !void {
        const id = self.by_fact.get(fact) orelse return;
        if (supplied.pattern == .ordinary) return;
        for (self.nodes.items(.seeds)[id.index()].items) |known|
            if (std.meta.eql(known, supplied)) return;
        try self.nodes.items(.seeds)[id.index()].append(gpa, supplied);
    }
};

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
        dependencies: std.ArrayList(Query) = .empty,
        cursor: usize = 0,
    };
    gpa: std.mem.Allocator,
    graph: *const RequestViewGraph,
    work: Work = if (@import("builtin").is_test) .{} else {},
    paths: std.ArrayList(Path) = .empty,
    path_index: std.AutoHashMapUnmanaged(Path, PathId) = .empty,
    results: std.AutoHashMapUnmanaged(Query, State) = .empty,
    active: std.AutoHashMapUnmanaged(ViewId, void) = .empty,
    seed_results: std.AutoHashMapUnmanaged(SeedQuery, Answer) = .empty,

    fn deinit(self: *@This()) void {
        self.paths.deinit(self.gpa);
        self.path_index.deinit(self.gpa);
        self.results.deinit(self.gpa);
        self.active.deinit(self.gpa);
        self.seed_results.deinit(self.gpa);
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
        const id = self.graph.by_fact.get(fact) orelse return null;
        const node_view = self.graph.nodes.get(id.index());
        const typing = context.summaries.flow.out.pool.view();
        if (!carriesArray(&typing, node_view.ty) and !node_view.numeric_operation) return null;
        const root: Query = .{ .view = id, .path = .root };
        if (self.results.get(root)) |known| return value(known);
        var frames: std.ArrayList(Frame) = .empty;
        defer {
            for (frames.items) |*frame| frame.dependencies.deinit(self.gpa);
            frames.deinit(self.gpa);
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
                    var leaving = frames.pop().?;
                    leaving.dependencies.deinit(self.gpa);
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
                        try frames.items[top].dependencies.append(self.gpa, .{ .view = source, .path = query.path });
                    },
                    .selected => {
                        const path = try self.prepend(view.projection, query.path);
                        try frames.items[top].dependencies.append(self.gpa, .{ .view = view.parent.?, .path = path });
                    },
                    .borrowed => {
                        if (view.parent) |target|
                            try frames.items[top].dependencies.append(self.gpa, .{ .view = target, .path = query.path })
                        else
                            merge(&frames.items[top].answer, null);
                        for (view.sources.items) |source| try frames.items[top].dependencies.append(self.gpa, .{ .view = source, .path = query.path });
                    },
                    .product => if (query.path != .root) {
                        const part = self.paths.items[@intFromEnum(query.path) - 1];
                        if (view.fields.get(part.head)) |child|
                            try frames.items[top].dependencies.append(self.gpa, .{ .view = child, .path = part.tail })
                        else
                            merge(&frames.items[top].answer, null);
                    },
                };
            }
            if (frames.items[top].answer != .yes and frames.items[top].cursor < frames.items[top].dependencies.items.len) {
                const child = frames.items[top].dependencies.items[frames.items[top].cursor];
                if (@import("builtin").is_test) self.work.edges += 1;
                if (self.results.get(child)) |known| {
                    merge(&frames.items[top].answer, value(known));
                    frames.items[top].cursor += 1;
                } else try frames.append(self.gpa, .{ .query = child });
                continue;
            }
            var leaving = frames.pop().?;
            defer leaving.dependencies.deinit(self.gpa);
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

    fn input(self: @This(), owner: InstanceId, parameter: u32, ty: TypeId, evaluator: *RequestViewEvaluator, path: RequestViewEvaluator.PathId) !?bool {
        _ = evaluator;
        const flow = self.summaries.flow;
        const current = self.summaries.view_context;
        const logical = flow.logical_origins.get(current) orelse current;
        if (owner != logical) return null;
        const key = flow.out.builder.instances.items[current.index()].key;
        if (path == .root) {
            const view = flow.out.pool.view();
            if (!carriesArray(&view, ty)) return false;
            return key.representations.len != 0 and key.representations[parameter];
        }
        // No runtime request tags cross an opaque entry. Its fixed written
        // requests are evaluated independently by seed(), including fields.
        if (self.summaries.view_incoming[logical.index()] == 0 and key.component_requests.len == 0) return false;
        return null;
    }

    fn seed(self: @This(), source_ty: TypeId, supplied: RequestValues.Seed, evaluator: *RequestViewEvaluator, path: RequestViewEvaluator.PathId) !?bool {
        const flow = self.summaries.flow;
        var current = supplied.pattern;
        var ty = source_ty;
        var remaining = path;
        var inherited = false;
        var visited: std.ArrayList(RequestViewEvaluator.SeedQuery) = .empty;
        defer visited.deinit(evaluator.gpa);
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
                    .array => patterns.nodes.items(.requested)[index],
                    .nominal => false,
                    .parameter, .projection, .admission, .joined => null,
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
                    .parameter, .projection, .admission, .joined => break :result null,
                    .array => request = request or patterns.nodes.items(.requested)[index],
                    .nominal => {},
                }
                current = try RequestValues.childPattern(flow, ty, .{ .pattern = current, .context = supplied.context }, part.head) orelse break :result null;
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
            };
            inherited = request and componentReceivesRootRequest(&view, part.head, ty);
        };
        const state: RequestViewEvaluator.Answer = if (answer) |known| (if (known) .yes else .no) else .unknown;
        for (visited.items) |query| try evaluator.seed_results.put(evaluator.gpa, query, state);
        return answer;
    }
};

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
