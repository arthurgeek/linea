const std = @import("std");

const token = @import("../lexer/token.zig");
const Ast = @import("../syntax/ast.zig").Ast;
const node = @import("../syntax/node.zig");
const ids = @import("ids.zig");
pub const schema = @import("schema.zig");
const constfold = @import("constfold.zig");
const expanded = @import("../syntax/expanded_program.zig");
const literal_text = @import("../support/text.zig");
const name_case = @import("../support/name_case.zig");

const StringId = @import("../support/interner.zig").StringId;
const BindingId = ids.BindingId;
const DeclId = node.DeclId;
const ExprId = node.ExprId;
const CaseOrdinal = expanded.CaseOrdinal;
const ComponentOrdinal = expanded.ComponentOrdinal;

pub const RenderError = std.mem.Allocator.Error || error{
    Overflow,
    GeneratedSourceTooLarge,
    UnsupportedReflectionTarget,
    ComponentPlaceOutsideLoop,
    MissingAnnotationValue,
    ComponentRequirementFailed,
    PayloadCaseValue,
    MissingParameter,
};

pub const ReflectedCasePlan = struct {
    match: ExprId,
    pattern: ExprId,
    subject: ExprId,
    subject_binding: BindingId,
    body: ExprId,
};

/// Project one argument from each occurrence of a nominal family on the
/// leading type-argument chain of a method result.
pub const ResultSelection = struct {
    family: DeclId,
    argument: u32,
    cases: bool = false,
};

/// Reflected traversal spellings, before lexical validation.
pub const ComponentTraversal = struct {
    result: ?ResultSelection = null,
    reversed: bool,
    kind: Kind,

    pub const Kind = enum { components, product, sum_cases, parameters };
};

pub fn selectedField(ast: *const Ast, id: ExprId, name: []const u8) ?ExprId {
    if (id == .none or ast.exprTag(id) != .field) return null;
    if (!std.mem.eql(u8, ast.tokenText(ast.exprMain(id)), name)) return null;
    return ast.unaryOperand(id);
}

pub fn componentTraversal(ast: *const Ast, id: ExprId) ?ComponentTraversal {
    const reversed = selectedField(ast, id, "reversed");
    const traversal = reversed orelse id;
    if (selectedField(ast, traversal, "components")) |root| {
        if (ast.exprTag(root) == .reflection_root) return .{ .reversed = reversed != null, .kind = .components };
        const product = selectedField(ast, root, "product") orelse return null;
        if (ast.exprTag(product) != .reflection_root) return null;
        return .{ .reversed = reversed != null, .kind = .product };
    }
    const cases = selectedField(ast, traversal, "cases") orelse return null;
    const sum = selectedField(ast, cases, "sum") orelse return null;
    if (ast.exprTag(sum) != .reflection_root) return null;
    return .{ .reversed = reversed != null, .kind = .sum_cases };
}

pub const ComponentLoopPlan = struct {
    loop: ExprId,
    binder: BindingId,
    body: ExprId,
    reversed: bool,
    packing: enum { none, direct, releasing } = .none,
    result: ?ResultSelection = null,
    kind: Kind = .active_components,

    pub const Kind = enum { active_components, product_components, static_cases, static_components, method_parameters };

    pub fn typeOnly(self: ComponentLoopPlan) bool {
        return self.kind == .product_components or self.kind == .static_components or self.kind == .method_parameters;
    }
};

pub const ComponentPlacePlan = struct {
    call: ExprId,
    loop: ExprId,
    subject_binding: BindingId,
};

pub const SameCasePlan = struct {
    match: ExprId,
    subject: ExprId,
    subject_binding: BindingId,
    same_body: ExprId,
    other_body: ?ExprId,
};

/// The resolver associates each written site with its declaration. Only
/// the argument key remains a spelling local to that declaration.
pub const AnnotationIds = std.AutoHashMapUnmanaged(token.TokenId, DeclId);

pub const AnnotationSelector = struct {
    declaration: DeclId = .none,
    key: token.TokenId = .none,
};

/// Annotation values are source expressions, not strings containing code.
/// Their names are resolved in the target declaration and copied through
/// the same generated import and binding replacement path as field types.
pub const FieldShape = enum { unknown, ordinary, optional, payloadless_enum, boolean, optional_choice };

/// The nominal declarations reached through aliases. A unary application
/// also exposes its one argument's head, independently of the outer type.
pub const FieldInfo = struct {
    shape: FieldShape = .unknown,
    decl: DeclId = .none,
    argument_decl: DeclId = .none,
};

pub const CopiedMetadataExpression = struct {
    expression: ExprId,
    text: []const u8,
};

/// A failed structural condition points at the input field. The diagnostic
/// text belongs to the template, and is decoded only when the condition fails.
pub const Rejection = struct {
    field: token.TokenId,
    value: ExprId = .none,
    message: ExprId,
    label: ExprId,
    duplicate: ?[]const u8 = null,
    unresolved_name: bool = false,
};

pub const MetadataPlan = struct {
    expression: ExprId,
    kind: Kind,
    subject: BindingId = .none,
    annotation: AnnotationSelector = .{},
    parameter_site: bool = false,
    result_site: ExprId = .none,
    variant_site: bool = false,
    across_parameters: bool = false,
    type_head: DeclId = .none,
    signature_only: bool = false,
    uniqueness: struct {
        group: token.TokenId = .none,
        method_scope: bool = false,
        folded: bool = false,
        prefix: ExprId = .none,
        nested: ExprId = .none,
        fixed: ExprId = .none,
        delimiters: ExprId = .none,
        preserve_suffix: ExprId = .none,
        rank: ?u32 = null,
        element: ?u32 = null,
        transform: Kind = .component_name,
    } = .{},
    // The descriptors belonging to a component requirement immediately
    // precede it in the member's metadata run.
    anchor_default: bool = false,
    product: bool = false,
    text: struct {
        prefix: ExprId = .none,
        forbid: ExprId = .none,
        forbid_after_prefix: ExprId = .none,
        alphabet: ExprId = .none,
        reject_folded: ExprId = .none,
        reject: ExprId = .none,
        reject_parts: ExprId = .none,
        reject_suffixes: ExprId = .none,
        span: ExprId = .none,
        unique_spans: bool = false,
        final_suffix: ExprId = .none,
        separator: ExprId = .none,
        span_name: ExprId = .none,
        span_names: ExprId = .none,
        minimum: ?u32 = null,
        maximum: ?u32 = null,
        element: ?u32 = null,
    } = .{},
    other: AnnotationSelector = .{},
    strict: bool = false,
    requirement: Condition = .{},

    pub const Kind = enum {
        case_has_annotation,
        case_interpolate,
        case_name,
        case_lower_name,
        case_documentation,
        case_ordinal,
        components_named,
        component_count,
        component_name,
        component_kebab_name,
        component_camel_name,
        component_documentation,
        component_ordinal,
        component_implementation,
        projected,
        parameter_count,
        parameter_name,
        parameter_convention,
        parameter_value,
        invoke,
        component_requirement,
        require_text,
        component_matches_literal,
        component_finite,
        component_is_constant,
        component_ordered,
        component_unique,
        component_include,
        component_has_default,
        component_default,
        component_has_annotation,
        component_annotation,
        component_annotation_count,
        component_annotation_name,
        product_has_field,
        product_common_source,
        product_exclude_bounds,
        product_has_annotation,
        product_annotation,
        product_annotation_count,
        product_documentation,
        component_payloadless_enum,
        component_boolean,
        component_type_head,
        component_argument_head,
        component_optional,
    };
};

/// A selector may be one declaration or a nonempty list of alternatives.
pub fn selectorList(ast: *const Ast, args: []const ExprId, index: usize) []const ExprId {
    const expression = args[index];
    return if (ast.exprTag(expression) == .array_literal) ast.call(expression).args else args[index..][0..1];
}

pub fn selectorText(ast: *const Ast, literal: token.TokenId) []const u8 {
    if (literal == .none) return "";
    const raw = ast.tokenText(literal);
    if (ast.tokenTag(literal) == .identifier) return raw;
    std.debug.assert(raw.len >= 2);
    return raw[1 .. raw.len - 1];
}

/// Select one actual annotation by its namespace and member.
/// Duplicate annotation identities are diagnosed in ordinary resolution.
pub fn findAnnotation(ast: *const Ast, annotation_ids: *const AnnotationIds, range: node.AnnotationRange, selector: AnnotationSelector) ?node.Annotation {
    if (selector.declaration == .none) return null;
    for (ast.siteAnnotations(range)) |annotation| {
        if (annotation_ids.get(annotation.namespace) == selector.declaration) return annotation;
    }
    return null;
}

/// All members and derives for one target share these observations. A
/// presence check acknowledges the site, but only a selected argument or
/// an emitted default accounts for its expression.
pub const SiteConsumer = struct {
    failed: bool = false,
    rejected: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    sites: std.AutoHashMapUnmanaged(token.TokenId, void) = .empty,
    arguments: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    names: std.AutoHashMapUnmanaged(ExprId, void) = .empty,
    defaults: std.AutoHashMapUnmanaged(ExprId, void) = .empty,

    pub fn deinit(self: *SiteConsumer, gpa: std.mem.Allocator) void {
        self.rejected.deinit(gpa);
        self.sites.deinit(gpa);
        self.arguments.deinit(gpa);
        self.names.deinit(gpa);
        self.defaults.deinit(gpa);
    }
};

/// A type parameter in a schema describes a value whose concrete type is
/// inferred by the consuming operation. This also admits structural names
/// with no lexical binding, which are checked by the name selector.
pub fn inferredArgument(ast: *const Ast, declaration: DeclId, written: node.TypeRef) bool {
    if (written.kind != .named) return false;
    for (ast.declTypeParams(declaration)) |param| {
        if (ast.tokenName(param.name) == ast.tokenName(written.name)) return true;
    }
    for (ast.typeArgs(written.args)) |argument| {
        if (inferredArgument(ast, declaration, argument)) return true;
    }
    return false;
}

/// A typed site uses the declaration's parameter order and names. Legacy
/// constants have no signature and continue to select the written keys.
pub fn parameterIndex(ast: *const Ast, declaration: DeclId, argument: node.AnnotationArgument, ordinal: usize) ?usize {
    const params = ast.declParams(declaration);
    if (argument.name == .none) return if (ordinal < params.len) ordinal else null;
    for (params, 0..) |param, index| {
        if (ast.tokenName(param.name) == ast.tokenName(argument.name)) return index;
    }
    return null;
}

fn writtenArgument(ast: *const Ast, annotation: node.Annotation, selector: AnnotationSelector) ExprId {
    const key = selectorText(ast, selector.key);
    const typed = ast.annotationTarget(selector.declaration) != null;
    for (ast.annotationArguments(annotation), 0..) |argument, ordinal| {
        if (argument.name == .none and key.len == 0) return argument.value;
        if (argument.name != .none and std.mem.eql(u8, ast.tokenText(argument.name), key)) return argument.value;
        if (typed and argument.name == .none and ordinal < ast.declParams(selector.declaration).len) {
            const param = ast.declParams(selector.declaration)[ordinal];
            if (std.mem.eql(u8, ast.tokenText(param.name), key)) return argument.value;
        }
    }
    return .none;
}

pub fn annotationValue(ast: *const Ast, annotation_ids: *const AnnotationIds, range: node.AnnotationRange, selector: AnnotationSelector) ExprId {
    const annotation = findAnnotation(ast, annotation_ids, range, selector) orelse return .none;
    const provided = writtenArgument(ast, annotation, selector);
    if (provided != .none or selector.key == .none or ast.annotationTarget(selector.declaration) == null) return provided;
    for (ast.declParams(selector.declaration)) |param| {
        if (std.mem.eql(u8, ast.tokenText(param.name), selectorText(ast, selector.key))) return param.default;
    }
    return .none;
}

pub fn collectMetadataExpressions(
    gpa: std.mem.Allocator,
    ast: *const Ast,
    annotation_ids: *const AnnotationIds,
    target: DeclId,
    members: []const ReflectionMemberPlan,
    result_chains: *const ResultChains,
    excluded_leading: ?node.Convention,
    out: *std.AutoHashMapUnmanaged(ExprId, void),
) std.mem.Allocator.Error!void {
    for (members) |member| for (member.metadata) |metadata| {
        switch (metadata.kind) {
            .product_annotation => {
                const value = annotationValue(ast, annotation_ids, ast.declAnnotationRange(target), metadata.annotation);
                if (value != .none) try out.put(gpa, value, {});
            },
            .component_default, .component_annotation => {
                if (metadata.variant_site) {
                    for (ast.declVariants(target)) |variant| {
                        const value = annotationValue(ast, annotation_ids, variant.annotations, metadata.annotation);
                        if (value != .none) try out.put(gpa, value, {});
                    }
                    continue;
                }
                if (metadata.result_site != .none) {
                    const chain = result_chains.get(metadata.result_site) orelse unreachable;
                    for (chain.sites) |site| {
                        const value = annotationValue(ast, annotation_ids, site.annotations, metadata.annotation);
                        if (value != .none) try out.put(gpa, value, {});
                    }
                    continue;
                }
                if (ast.declTag(target) != .struct_ and ast.declTag(target) != .trait_) continue;
                for (ast.declFields(target)) |field| {
                    if (metadata.parameter_site) {
                        if (field.signature == .none) continue;
                        for (signatureParameters(ast, field.signature, excluded_leading)) |parameter| {
                            const value = annotationValue(ast, annotation_ids, parameter.annotations, metadata.annotation);
                            if (value != .none) try out.put(gpa, value, {});
                        }
                        continue;
                    }
                    const value = if (metadata.kind == .component_default) field.default_value else annotationValue(ast, annotation_ids, field.annotations, metadata.annotation);
                    if (value != .none) try out.put(gpa, value, {});
                }
            },
            else => {},
        }
    };
}

pub fn annotationPresent(ast: *const Ast, annotation_ids: *const AnnotationIds, range: node.AnnotationRange, selector: AnnotationSelector) bool {
    if (selector.key == .none) return findAnnotation(ast, annotation_ids, range, selector) != null;
    const site = findAnnotation(ast, annotation_ids, range, selector) orelse return false;
    return writtenArgument(ast, site, selector) != .none;
}

fn annotationCount(ast: *const Ast, annotation_ids: *const AnnotationIds, range: node.AnnotationRange, selector: AnnotationSelector) u64 {
    const site = findAnnotation(ast, annotation_ids, range, selector) orelse return 0;
    const value = writtenArgument(ast, site, selector);
    if (value == .none) return 0;
    return if (ast.exprTag(value) == .array_literal or ast.exprTag(value) == .tuple_literal)
        ast.call(value).args.len
    else
        1;
}

/// An interpolated literal whose every value is a descriptor written without
/// a format. Expansion writes it as the one plain literal it spells, so it is
/// a `Str`. Its values are the descriptors at `metadata_start` onwards in
/// `ReflectionMemberPlan.metadata`, one per value, in order.
pub const TextPlan = struct {
    literal: ExprId,
    metadata_start: u32,
};

/// A branch or requirement reads the descriptors in this slice of the
/// member's metadata. A direct predicate binds the resulting arguments to
/// the ordinary function's parameters.
pub const Condition = struct {
    metadata_start: u32 = 0,
    metadata_end: u32 = 0,
    predicate: ?Predicate = null,
};

pub const DecisionPlan = struct {
    conditional: ExprId,
    condition: Condition,
};

/// A `let` or `var` a template member declares and uses. Where expansion
/// drops every use of one copy of it with an unselected branch, that copy is
/// renamed with a leading `_`, as a parameter whose uses were dropped is, so
/// the template is not refused for what one target's descriptors selected.
pub const ErasableLocal = struct {
    declaration: token.TokenId,
};

/// One use of `ReflectionMemberPlan.erasable_locals[local]`.
pub const ErasableUse = struct {
    local: u32,
    at: token.TokenId,
};

/// The resolved function and the call which supplies its scalar inputs.
/// The declaration, rather than the spelling at the call, identifies the
/// body to evaluate. Only a single expression is admitted.
pub const Predicate = struct {
    function: DeclId,
    call: ExprId,
    inverted: bool,

    fn body(self: Predicate, ast: *const Ast) ExprId {
        return ast.blockOf(ast.declBody(self.function)).tail;
    }

    pub fn admits(self: Predicate, gpa: std.mem.Allocator, ast: *const Ast, metadata: []const MetadataPlan) !bool {
        const params = ast.declParams(self.function);
        const args = ast.call(self.call).args;
        if (params.len != args.len) return false;
        for (ast.callNames(self.call)) |name| if (name != .none) return false;
        const block = ast.blockOf(ast.declBody(self.function));
        if (block.stmts.len() != 0 or block.tail == .none) return false;
        var descriptors: u32 = 0;
        for (params, args) |param, arg| {
            if (param.convention != .read or param.default != .none) return false;
            if (decidable(ast, arg, metadata, &descriptors, .{}) != inputKind(ast, param)) return false;
        }
        if (descriptors == 0) return false;
        var scratch = std.heap.stackFallback(512, gpa);
        const allocator = scratch.get();
        var names = try ast.parameterNames(allocator, params);
        defer names.deinit(allocator);
        return decidable(ast, block.tail, &.{}, &descriptors, .{ .params = params, .names = names }) == .boolean;
    }

    fn inputKind(ast: *const Ast, param: node.Param) Decidable {
        return if (std.mem.eql(u8, ast.tokenText(param.written.name), "Bool")) .boolean else .integer;
    }
};

const Inputs = struct {
    params: []const node.Param = &.{},
    names: std.AutoHashMapUnmanaged(StringId, u32) = .empty,
    values: []const u64 = &.{},

    fn index(self: Inputs, ast: *const Ast, id: ExprId) ?u32 {
        return self.names.get(ast.tokenName(ast.exprMain(id)));
    }
};

/// What a decidable condition's subexpression evaluates to.
const Decidable = enum { boolean, integer, name };

/// Validation and evaluation share the classification of a reflected value.
fn descriptorCategory(kind: MetadataPlan.Kind) ?Decidable {
    return switch (kind) {
        .components_named, .case_has_annotation, .component_finite, .component_is_constant, .component_ordered, .component_matches_literal, .component_has_default, .component_has_annotation, .product_has_annotation, .product_has_field, .product_common_source, .component_payloadless_enum, .component_boolean, .component_type_head, .component_argument_head, .component_optional => .boolean,
        .case_ordinal, .component_count, .parameter_count, .component_ordinal, .component_annotation_count, .product_annotation_count => .integer,
        .component_name, .parameter_name, .parameter_convention, .component_annotation_name, .case_name, .case_lower_name => .name,
        .parameter_value, .invoke, .projected, .component_implementation, .case_documentation, .component_kebab_name, .component_camel_name, .component_documentation, .case_interpolate, .component_default, .component_annotation, .component_requirement, .require_text, .component_unique, .component_include, .product_exclude_bounds, .product_annotation, .product_documentation => null,
    };
}

/// Whether expansion can evaluate `id` from the descriptors in `metadata`
/// alone, and to which kind of value: a `Bool` descriptor, an integer one, a
/// literal, or `!`, `&&`, `||`, `==` and `!=` over two values of one kind,
/// an order comparison of two integers, or parentheses over those. `descriptors` counts the descriptors read, so a caller can
/// refuse a condition that reads none.
fn decidable(ast: *const Ast, id: ExprId, metadata: []const MetadataPlan, descriptors: *u32, inputs: Inputs) ?Decidable {
    switch (ast.exprTag(id)) {
        .grouped => return decidable(ast, ast.unaryOperand(id), metadata, descriptors, inputs),
        .not => return if (decidable(ast, ast.unaryOperand(id), metadata, descriptors, inputs) == .boolean) .boolean else null,
        .logical_and, .logical_or => {
            const operands = ast.binary(id);
            if (decidable(ast, operands.lhs, metadata, descriptors, inputs) != .boolean) return null;
            if (decidable(ast, operands.rhs, metadata, descriptors, inputs) != .boolean) return null;
            return .boolean;
        },
        .eq, .ne => {
            const operands = ast.binary(id);
            const lhs = decidable(ast, operands.lhs, metadata, descriptors, inputs) orelse return null;
            if (decidable(ast, operands.rhs, metadata, descriptors, inputs) != lhs) return null;
            if (lhs != .boolean and !comparesDescriptor(ast, operands.lhs, operands.rhs, metadata, inputs)) return null;
            return .boolean;
        },
        .lt, .le, .gt, .ge => {
            const operands = ast.binary(id);
            if (decidable(ast, operands.lhs, metadata, descriptors, inputs) != .integer) return null;
            if (decidable(ast, operands.rhs, metadata, descriptors, inputs) != .integer) return null;
            if (!comparesDescriptor(ast, operands.lhs, operands.rhs, metadata, inputs)) return null;
            return .boolean;
        },
        .bool_literal => return .boolean,
        .str_literal => return .name,
        .int_literal => return if (integerLiteral(ast, id) != null) .integer else null,
        .name_ref => return Predicate.inputKind(ast, inputs.params[inputs.index(ast, id) orelse return null]),
        .field, .call => {
            const kind = descriptorKind(id, metadata) orelse return null;
            descriptors.* += 1;
            return descriptorCategory(kind);
        },
        else => return null,
    }
}

/// Whether one side of an integer comparison is a descriptor, so the checker
/// reads a literal on the other side as the descriptor's `UInt64`. Two
/// literals compared are `Int64`, which may refuse a literal expansion could
/// read, so that comparison is ordinary code.
fn comparesDescriptor(ast: *const Ast, lhs: ExprId, rhs: ExprId, metadata: []const MetadataPlan, inputs: Inputs) bool {
    if (inputs.params.len != 0) {
        return ast.exprTag(ast.withoutGroups(lhs)) == .name_ref or ast.exprTag(ast.withoutGroups(rhs)) == .name_ref;
    }
    return descriptorKind(ast.withoutGroups(lhs), metadata) != null or descriptorKind(ast.withoutGroups(rhs), metadata) != null;
}

fn descriptorFor(id: ExprId, metadata: []const MetadataPlan) ?MetadataPlan {
    for (metadata) |entry| {
        if (entry.expression == id) return entry;
    }
    return null;
}

fn descriptorKind(id: ExprId, metadata: []const MetadataPlan) ?MetadataPlan.Kind {
    return (descriptorFor(id, metadata) orelse return null).kind;
}

/// Read a positional selector as a decimal ordinal. This is a literal
/// selector, never an expression evaluated in the target's scope.
pub fn decimalOrdinal(ast: *const Ast, id: ExprId) ?u32 {
    if (ast.exprTag(id) != .int_literal) return null;
    const spelling = ast.tokenText(ast.exprMain(id));
    if (spelling.len == 0) return null;
    for (spelling) |byte| if (!std.ascii.isDigit(byte)) return null;
    return std.math.cast(u32, integerLiteral(ast, id) orelse return null);
}

pub fn integerLiteral(ast: *const Ast, id: ExprId) ?u64 {
    return std.fmt.parseInt(u64, ast.tokenText(ast.exprMain(id)), 0) catch null;
}

/// Whether expansion decides the `if` whose condition is `condition`, given
/// the descriptors resolving that condition recorded. A condition that reads
/// no descriptor is ordinary code.
pub fn decidesCondition(ast: *const Ast, condition: ExprId, metadata: []const MetadataPlan) bool {
    var descriptors: u32 = 0;
    return decidable(ast, condition, metadata, &descriptors, .{}) == .boolean and descriptors != 0;
}

pub const OrdinalPlan = struct {
    call: ExprId,
    operand: ExprId,
};

/// One `reflect.wrap(value)`: the callee is rendered as the contextual
/// variant reference `.wrap`, which names no variant. The checker selects the
/// variant whose one payload is the type of `parameter`, and the text written
/// after checking names that variant in its place.
pub const WrapPlan = struct {
    call: ExprId,
    callee: ExprId,
    parameter: u32,
};

pub const FreeReference = struct {
    at: token.TokenId,
    member: token.TokenId,
    /// How the generated member spells the name: through the import of the
    /// trait's module, through an import of its own, or as written.
    route: Route = .through_trait,

    pub const Route = union(enum) {
        /// Qualified by the trait's module, where the target imports it.
        through_trait,
        /// Qualified by this alias, an import of the declaring module.
        through: []const u8,
        /// Written as the template wrote it, because the target's module
        /// already reaches the same declaration by that name.
        as_written,
    };

    /// Whether rendering replaces the reference's token, given the trait's
    /// qualifier.
    fn rewritten(self: FreeReference, qualifier: ?[]const u8) bool {
        return switch (self.route) {
            .through_trait => qualifier != null,
            .through => true,
            .as_written => false,
        };
    }
};

pub const TypeParameterReference = struct { at: token.TokenId, parameter: u32, selection_base: bool = false };

/// Where a template member names one of its own type parameters: the
/// parameter's declaration or a use of it, and the parameter's position.
pub const MemberTypeParameterReference = struct { at: token.TokenId, parameter: u32 };

pub const ParameterReference = struct { at: token.TokenId, contract: bool = false };

pub const ParameterPlan = struct {
    declaration: token.TokenId,
    references: []ParameterReference,
};

pub const ConstructionSelector = enum {
    product,
    case,
    checked_newtype,
    empty_case,

    pub fn admits(self: ConstructionSelector, target: node.Decl.Tag) bool {
        return switch (self) {
            .product => target == .struct_ or target == .trait_,
            .case => target == .struct_ or target == .enum_,
            .checked_newtype => target == .newtype,
            .empty_case => target == .enum_,
        };
    }
};

pub const ConstructionPlan = struct {
    call: ExprId,
    recipe: ExprId,
    finalization: ExprId,
    result: BindingId,
    selector: ConstructionSelector,
    first_annotation: ?AnnotationSelector = null,
};

pub const ComponentTypePlan = struct {
    tokens: token.TokenRange,
    selection_base: bool = false,
    parameter: ?u32 = null,
    is_parameter: bool = false,
    pack_input: bool = false,
};

/// One nonempty product type fold. The constructor and element recipe
/// retain their authored tokens; concrete component types are rendered by
/// the same spelling table as construction recipes.
pub const TypeFoldPlan = struct {
    tokens: token.TokenRange,
    constructor: token.TokenRange,
    element: token.TokenRange,
    associated: token.TokenId = .none,
    mapper: ?token.TokenRange = null,
};

pub const ValueFoldPlan = struct { call: ExprId, seed: ExprId, step: ExprId, input: ExprId };

pub const ComponentCoverage = enum { all, first, remainder };

pub const LocalRename = struct {
    at: token.TokenId,
    binding: BindingId,
    kind: enum { plain, field_value, field_binder, capture } = .plain,
    source: BindingId = .none,
    coverage: ComponentCoverage = .all,
};

/// A selected type or case, retaining its authored diagnostic position.
pub const ResultSite = struct {
    name: token.TokenId,
    annotations: node.AnnotationRange,
};

pub const ResultChain = struct {
    offsets: []const u32,
    sites: []const ResultSite,

    fn at(self: ResultChain, method: usize) []const ResultSite {
        return self.sites[self.offsets[method]..self.offsets[method + 1]];
    }
};

pub const ResultChains = std.AutoHashMapUnmanaged(ExprId, ResultChain);

pub const ComponentTypes = struct {
    result_chains: *const ResultChains,
    offsets: []const u32,
    text: []const []const u8,
    parameter_offsets: []const u32 = &.{},
    parameters: []const []const u8 = &.{},

    pub fn parameter(self: ComponentTypes, method: usize, index: usize) []const u8 {
        return self.parameters[self.parameter_offsets[method] + index];
    }
};

pub const ReflectionMemberPlan = struct {
    member: DeclId,
    cases: []const ReflectedCasePlan,
    same_cases: []const SameCasePlan,
    loops: []const ComponentLoopPlan,
    places: []const ComponentPlacePlan,
    metadata: []const MetadataPlan,
    ordinals: []const OrdinalPlan,
    wraps: []const WrapPlan = &.{},
    parameters: []const ParameterPlan,
    type_parameters: []const TypeParameterReference = &.{},
    /// The member's own type parameters, renamed where the target or the
    /// derive spells the same name, so a component type naming the target's
    /// parameter is not captured by the member's.
    member_type_parameters: []const MemberTypeParameterReference = &.{},
    constructions: []const ConstructionPlan = &.{},
    component_types: []const ComponentTypePlan = &.{},
    type_fold: ?TypeFoldPlan = null,
    value_folds: []const ValueFoldPlan = &.{},
    locals: []const LocalRename = &.{},
    texts: []const TextPlan = &.{},
    decisions: []const DecisionPlan = &.{},
    erasable_locals: []const ErasableLocal = &.{},
    erasable_uses: []const ErasableUse = &.{},

    pub fn deinit(self: *const ReflectionMemberPlan, gpa: std.mem.Allocator) void {
        gpa.free(self.cases);
        gpa.free(self.same_cases);
        gpa.free(self.loops);
        gpa.free(self.places);
        gpa.free(self.metadata);
        gpa.free(self.ordinals);
        gpa.free(self.wraps);
        for (self.parameters) |parameter| gpa.free(parameter.references);
        gpa.free(self.parameters);
        gpa.free(self.type_parameters);
        gpa.free(self.member_type_parameters);
        gpa.free(self.constructions);
        gpa.free(self.component_types);
        gpa.free(self.value_folds);
        gpa.free(self.locals);
        gpa.free(self.texts);
        gpa.free(self.decisions);
        gpa.free(self.erasable_locals);
        gpa.free(self.erasable_uses);
    }
};

pub const OriginSegment = struct {
    start: u32,
    end: u32,
    template_expr: ExprId,
    template_type: ?token.TokenRange = null,
    case_ordinal: ?CaseOrdinal,
    component_ordinal: ?ComponentOrdinal,
    /// The text is copied as the target or the derive writes it: a
    /// component's type, or a template argument.
    copied: bool = false,
};

/// The name the rendered `.wrap` placeholder spells. The checker reads the
/// reference by its position, never by this name, so a variant named `wrap`
/// is not confused with it.
pub const wrap_placeholder = "wrap";

/// One rendered `reflect.wrap`: where in the member's text the placeholder's
/// name starts, and which of the member's parameters it wraps.
pub const RenderedWrap = struct {
    offset: u32,
    parameter: u32,
};

pub const RenderedMember = struct {
    text: []u8,
    origins: []OriginSegment,
    wraps: []RenderedWrap,

    pub fn deinit(self: *RenderedMember, gpa: std.mem.Allocator) void {
        gpa.free(self.text);
        gpa.free(self.origins);
        gpa.free(self.wraps);
        self.* = undefined;
    }
};

const Operation = struct {
    span: @import("../support/span.zig").Span,
    kind: Kind,
    index: u32,

    const Kind = enum { case, same_case, loop, place, metadata, text, decision, erasable_declaration, erasable_use, ordinal, free_reference, parameter_declaration, parameter_reference, parameter_contract_reference, type_parameter, member_type_parameter, construction, component_type, type_fold, value_fold, local, wrap };

    fn before(_: void, lhs: Operation, rhs: Operation) bool {
        if (lhs.span.start != rhs.span.start) return lhs.span.start < rhs.span.start;
        if (lhs.span.end != rhs.span.end) return lhs.span.end > rhs.span.end;
        return lhs.kind == .local and rhs.kind != .local;
    }
};

const BindingKey = struct {
    subject: BindingId,
    case: CaseOrdinal,
    component: ComponentOrdinal,
};

const RenderState = struct {
    case: ?CaseOrdinal = null,
    component: ?ComponentOrdinal = null,
    parameter: ?u32 = null,
    result: ?ResultSite = null,

    fn ordinal(self: RenderState) RenderError!usize {
        if (self.parameter) |index| return index;
        return ordinalIndex(self.component orelse return error.ComponentPlaceOutsideLoop);
    }
};

fn ordinalIndex(ordinal: anytype) usize {
    return @intFromEnum(ordinal);
}

pub fn validPrefixes(memo: *const constfold.Memo, value: constfold.Value) bool {
    if (value == .string) return value.string.len != 0;
    if (value != .aggregate) return false;
    const list = memo.pool.get(value.aggregate);
    if (list != .array or list.array.len == 0) return false;
    for (list.array) |item| {
        const prefix = memo.pool.get(item);
        if (prefix != .string or prefix.string.len == 0) return false;
    }
    return true;
}

/// The same grouping drives the projected type, a packed expression and
/// each place selected from it. A wide signature splits into equal runs
/// of ceil(count / max_tuple_arity), with a possibly shorter final run.
/// Only groups of two or more need a tuple. The path is logarithmic in
/// the number of parameters and never uses an oversized tuple.
pub const PackedPosition = struct {
    path: [@bitSizeOf(usize)]u8 = undefined,
    depth: usize = 0,
    opens: usize = 0,
    closes: usize = 0,

    pub fn of(count: usize, index: usize) PackedPosition {
        std.debug.assert(index < count);
        var result: PackedPosition = .{};
        var remaining = count;
        var offset = index;
        while (remaining > 1) {
            const width = 1 + (remaining - 1) / node.max_tuple_arity;
            const field = offset / width;
            result.path[result.depth] = @intCast(field);
            result.depth += 1;
            if (offset == 0) result.opens += 1;
            if (offset + 1 == remaining) result.closes += 1;
            remaining = @min(width, remaining - field * width);
            offset %= width;
        }
        return result;
    }
};

test "packed signatures retain every place across nested tuple boundaries" {
    for ([_]usize{ 1, 2, 7, 8, 9, 16, 17, 63, 64, 65, 511, 512, 513 }) |count| {
        var tree_depth: usize = 0;
        var previous: ?PackedPosition = null;
        for (0..count) |index| {
            const next = PackedPosition.of(count, index);
            tree_depth += next.opens;
            try std.testing.expectEqual(next.depth, tree_depth);
            if (previous) |prior| {
                const path = next.path[0..next.depth];
                const prior_path = prior.path[0..prior.depth];
                try std.testing.expect(std.mem.order(u8, prior_path, path) == .lt);
                try std.testing.expect(!std.mem.startsWith(u8, path, prior_path));
            }
            for (next.path[0..next.depth]) |field| try std.testing.expect(field < node.max_tuple_arity);
            tree_depth -= next.closes;
            previous = next;
        }
        try std.testing.expectEqual(@as(usize, 0), tree_depth);
    }
}

/// Select the same signature slice for projection, traversal and invocation.
/// Only the first parameter can be supplied separately by the adapter.
pub fn signatureParameters(ast: *const Ast, signature: DeclId, excluded_leading: ?node.Convention) []const node.Param {
    const parameters = ast.declParams(signature);
    if (parameters.len != 0 and parameters[0].convention == excluded_leading) return parameters[1..];
    return parameters;
}

const Renderer = struct {
    excluded_leading: ?node.Convention,
    gpa: std.mem.Allocator,
    ast: *const Ast,
    plan: *const ReflectionMemberPlan,
    free_references: []const FreeReference,
    qualifier: ?[]const u8,
    template_arguments: []const []const u8,
    source: []const u8,
    target: DeclId,
    component_types: ComponentTypes,
    annotation_ids: *const AnnotationIds,
    consumer: ?*SiteConsumer,
    schemas: *schema.Index,
    schema_key: schema.Key,
    names: constfold.Names,
    folded: *constfold.Memo,
    metadata_expressions: []const CopiedMetadataExpression,
    component_shapes: []const FieldInfo,
    rejection: *?Rejection,
    checked_option_qualifier: ?[]const u8,
    out: std.ArrayList(u8) = .empty,
    origins: std.ArrayList(OriginSegment) = .empty,
    /// The origins begun and not yet ended, innermost last.
    open_origins: std.ArrayList(usize) = .empty,
    wraps: std.ArrayList(RenderedWrap) = .empty,
    operations: []Operation,
    bindings: std.ArrayList([]const u8) = .empty,
    binding_index: std.AutoHashMapUnmanaged(BindingKey, u32) = .empty,
    field_names: std.StringHashMapUnmanaged(node.Field) = .empty,
    field_graphs: std.AutoHashMapUnmanaged(ExprId, schema.FieldGraph) = .empty,
    // One set per expanded member. Keys backed by decoded literals live
    // until the member is complete, independently of the source tokens.
    unique_names: std.StringHashMapUnmanaged(u32) = .empty,
    /// The identifiers the target and the derive spell, shared by every
    /// member rendered for one derive.
    spelled: *const Spelled,
    /// The identifiers the member spells and the names this rendering made.
    occupied: std.StringHashMapUnmanaged(void) = .empty,
    parameter_used: []bool,
    /// The name each of the member's own type parameters is written with,
    /// made on first use.
    member_type_names: [][]const u8,
    parameter_positions: std.ArrayList(struct { parameter: u32, offset: u32 }) = .empty,
    /// Each copy of an erasable local the output declares, in output order.
    local_copies: std.ArrayList(struct { local: u32, offset: u32, used: bool = false }) = .empty,
    /// The copy each erasable local's uses currently reach, or `no_copy`.
    current_copy: []u32,

    fn deinit(self: *Renderer) void {
        self.out.deinit(self.gpa);
        self.origins.deinit(self.gpa);
        self.open_origins.deinit(self.gpa);
        self.wraps.deinit(self.gpa);
        self.parameter_positions.deinit(self.gpa);
        self.local_copies.deinit(self.gpa);
        for (self.bindings.items) |name| self.gpa.free(name);
        self.bindings.deinit(self.gpa);
        for (self.member_type_names) |name| if (name.len != 0) self.gpa.free(name);
        self.gpa.free(self.member_type_names);
        self.binding_index.deinit(self.gpa);
        self.field_names.deinit(self.gpa);
        var graphs = self.field_graphs.valueIterator();
        while (graphs.next()) |graph| graph.deinit(self.gpa);
        self.field_graphs.deinit(self.gpa);
        var names = self.unique_names.keyIterator();
        while (names.next()) |name| self.gpa.free(name.*);
        self.unique_names.deinit(self.gpa);
        self.occupied.deinit(self.gpa);
    }

    fn append(self: *Renderer, bytes: []const u8) RenderError!void {
        if (bytes.len > std.math.maxInt(u32) - self.out.items.len) return error.GeneratedSourceTooLarge;
        try self.out.appendSlice(self.gpa, bytes);
    }

    fn caseCount(self: *const Renderer) RenderError!usize {
        return switch (self.ast.declTag(self.target)) {
            .struct_, .newtype, .trait_ => 1,
            .enum_ => self.ast.declVariants(self.target).len,
            else => error.UnsupportedReflectionTarget,
        };
    }

    fn componentCount(self: *const Renderer, case: CaseOrdinal) RenderError!usize {
        return switch (self.ast.declTag(self.target)) {
            .struct_, .trait_ => self.ast.declFields(self.target).len,
            .newtype => 1,
            .enum_ => self.ast.variantFields(self.ast.declVariants(self.target)[ordinalIndex(case)]).len,
            else => error.UnsupportedReflectionTarget,
        };
    }

    fn binding(self: *const Renderer, subject: BindingId, case: CaseOrdinal, component: ComponentOrdinal) RenderError![]const u8 {
        const index = self.binding_index.get(.{ .subject = subject, .case = case, .component = component }) orelse
            return error.ComponentPlaceOutsideLoop;
        return self.bindings.items[index];
    }

    /// Whether a generated name is one the member, the target or the derive
    /// spells, or one this rendering already made.
    fn taken(self: *const Renderer, name: []const u8) bool {
        return self.spelled.contains(name) or self.occupied.contains(name);
    }

    /// The name a member's own type parameter is written with: its own, unless
    /// the target or the derive spells it, which would make a component type
    /// or a template argument naming the target's parameter name the
    /// member's instead.
    fn memberTypeName(self: *Renderer, reference: MemberTypeParameterReference) RenderError![]const u8 {
        const made = self.member_type_names[reference.parameter];
        if (made.len != 0) return made;
        const written = self.ast.tokenText(reference.at);
        if (!self.spelled.contains(written)) return written;
        var suffix: u32 = 0;
        while (true) : (suffix = try std.math.add(u32, suffix, 1)) {
            const candidate = try std.fmt.allocPrint(self.gpa, "_Linea{s}{d}", .{ written, suffix });
            if (self.taken(candidate)) {
                self.gpa.free(candidate);
                continue;
            }
            self.occupied.put(self.gpa, candidate, {}) catch |err| {
                self.gpa.free(candidate);
                return err;
            };
            self.member_type_names[reference.parameter] = candidate;
            return candidate;
        }
    }

    fn buildBindings(self: *Renderer, derive: DeclId) RenderError!void {
        const tokens = self.ast.declTokens(self.plan.member);
        for (tokens.start.index()..tokens.end.index()) |i| {
            const at = token.TokenId.at(@intCast(i));
            if (self.ast.tokenTag(at) == .identifier) {
                try self.occupied.put(self.gpa, self.ast.tokenText(at), {});
            }
        }

        var subjects: std.ArrayList(BindingId) = .empty;
        defer subjects.deinit(self.gpa);
        for (self.plan.cases) |case| {
            var found = false;
            for (subjects.items) |subject| {
                if (subject == case.subject_binding) {
                    found = true;
                    break;
                }
            }
            if (!found) try subjects.append(self.gpa, case.subject_binding);
        }
        for (self.plan.same_cases) |same_case| {
            var found = false;
            for (subjects.items) |subject| {
                if (subject == same_case.subject_binding) {
                    found = true;
                    break;
                }
            }
            if (!found) try subjects.append(self.gpa, same_case.subject_binding);
        }

        var local_subjects: std.AutoHashMapUnmanaged(BindingId, ComponentCoverage) = .empty;
        defer local_subjects.deinit(self.gpa);
        for (self.plan.locals) |local| {
            if (local.kind == .capture) continue;
            const entry = try local_subjects.getOrPut(self.gpa, local.binding);
            if (!entry.found_existing) {
                entry.value_ptr.* = local.coverage;
                try subjects.append(self.gpa, local.binding);
            } else {
                std.debug.assert(entry.value_ptr.* == local.coverage);
            }
        }
        const case_count = try self.caseCount();
        const Component = struct { case: CaseOrdinal, component: ComponentOrdinal };
        var next_local: std.AutoHashMapUnmanaged(Component, u32) = .empty;
        defer next_local.deinit(self.gpa);
        for (subjects.items, 0..) |subject, subject_ordinal| {
            const coverage = local_subjects.get(subject) orelse .all;
            for (0..case_count) |case_index| {
                const case: CaseOrdinal = @enumFromInt(case_index);
                const component_count = try self.componentCount(case);
                const start = if (coverage == .remainder) @min(component_count, 1) else 0;
                const end = if (coverage == .first) @min(component_count, 1) else component_count;
                for (start..end) |component_index| {
                    const component: ComponentOrdinal = @enumFromInt(component_index);
                    const cursor = try next_local.getOrPut(self.gpa, .{ .case = case, .component = component });
                    if (!cursor.found_existing) cursor.value_ptr.* = 0;
                    const ordinal = std.math.cast(u32, subject_ordinal) orelse return error.Overflow;
                    const index = try self.freshBinding(derive.index(), case_index, component_index, @max(ordinal, cursor.value_ptr.*), cursor.value_ptr);
                    try self.binding_index.put(self.gpa, .{ .subject = subject, .case = case, .component = component }, index);
                }
            }
        }
    }

    fn freshBinding(self: *Renderer, source: usize, case: usize, component: usize, ordinal: usize, next: ?*u32) RenderError!u32 {
        var local = std.math.cast(u32, ordinal) orelse return error.Overflow;
        while (true) : (local = try std.math.add(u32, local, 1)) {
            const candidate = try std.fmt.allocPrint(self.gpa, "_linea_derive_{d}_{d}_{d}_{d}", .{ source, case, component, local });
            if (self.taken(candidate)) {
                self.gpa.free(candidate);
                continue;
            }
            errdefer self.gpa.free(candidate);
            const index = std.math.cast(u32, self.bindings.items.len) orelse return error.Overflow;
            try self.occupied.put(self.gpa, candidate, {});
            errdefer _ = self.occupied.remove(candidate);
            const following = if (next != null) try std.math.add(u32, local, 1) else 0;
            try self.bindings.append(self.gpa, candidate);
            if (next) |cursor| cursor.* = following;
            return index;
        }
    }

    fn firstOperation(self: *const Renderer, start: u32) usize {
        var lo: usize = 0;
        var hi = self.operations.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            if (self.operations[mid].span.start < start) lo = mid + 1 else hi = mid;
        }
        return lo;
    }

    fn renderRange(self: *Renderer, start: u32, end: u32, state: RenderState) RenderError!void {
        return self.renderRangeWithLocals(start, end, state, true);
    }

    fn renderRangeWithLocals(self: *Renderer, start: u32, end: u32, state: RenderState, locals: bool) RenderError!void {
        var copied = start;
        var i = self.firstOperation(start);
        while (i < self.operations.len) : (i += 1) {
            const operation = self.operations[i];
            if (operation.span.start >= end) break;
            if (!locals and operation.kind == .local) continue;
            if (operation.span.start < copied or operation.span.end > end) continue;
            try self.append(self.source[copied..operation.span.start]);
            switch (operation.kind) {
                .construction => try self.renderConstruction(self.plan.constructions[operation.index], state),
                .type_fold => try self.renderTypeFold(self.plan.type_fold.?),
                .value_fold => try self.renderValueFold(self.plan.value_folds[operation.index], state),
                .component_type => {
                    const case = state.case orelse return error.UnsupportedReflectionTarget;
                    const component = state.component orelse return error.ComponentPlaceOutsideLoop;
                    const at = self.component_types.offsets[ordinalIndex(case)] + ordinalIndex(component);
                    const plan = self.plan.component_types[operation.index];
                    if (plan.selection_base) try self.append("(");
                    if (plan.pack_input) {
                        try self.appendPackedInput(state);
                    } else if (state.parameter orelse plan.parameter) |index| {
                        const field = try self.componentField(state);
                        const parameters = signatureParameters(self.ast, field.signature, self.excluded_leading);
                        if (index >= parameters.len) {
                            self.rejection.* = .{ .field = field.name, .message = .none, .label = .none };
                            return error.MissingParameter;
                        }
                        try self.appendCopied(self.component_types.parameter(at, index), state);
                    } else try self.appendCopied(self.component_types.text[at], state);
                    if (plan.selection_base) try self.append(")");
                },
                .local => try self.renderLocal(self.plan.locals[operation.index], state),
                .case => try self.renderCase(self.plan.cases[operation.index], state),
                .same_case => try self.renderSameCase(self.plan.same_cases[operation.index], state),
                .loop => try self.renderLoop(self.plan.loops[operation.index], state),
                .place => try self.renderPlace(self.plan.places[operation.index], state),
                .metadata => try self.renderMetadata(self.plan.metadata[operation.index], state),
                .text => try self.renderText(self.plan.texts[operation.index], state),
                .decision => try self.renderDecision(self.plan.decisions[operation.index], state),
                .ordinal => try self.renderOrdinal(self.plan.ordinals[operation.index]),
                .wrap => try self.renderWrap(self.plan.wraps[operation.index]),
                .member_type_parameter => try self.append(try self.memberTypeName(self.plan.member_type_parameters[operation.index])),
                .type_parameter => {
                    const reference = self.plan.type_parameters[operation.index];
                    if (reference.selection_base) try self.append("(");
                    try self.appendCopied(self.template_arguments[reference.parameter], state);
                    if (reference.selection_base) try self.append(")");
                },
                .free_reference => try self.renderFreeReference(self.free_references[operation.index]),
                .parameter_declaration, .parameter_contract_reference => {
                    const offset = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
                    try self.parameter_positions.append(self.gpa, .{ .parameter = operation.index, .offset = offset });
                    try self.append(self.source[operation.span.start..operation.span.end]);
                },
                .parameter_reference => {
                    self.parameter_used[operation.index] = true;
                    try self.append(self.source[operation.span.start..operation.span.end]);
                },
                .erasable_declaration => {
                    const offset = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
                    self.current_copy[operation.index] = std.math.cast(u32, self.local_copies.items.len) orelse return error.Overflow;
                    try self.local_copies.append(self.gpa, .{ .local = operation.index, .offset = offset });
                    try self.append(self.source[operation.span.start..operation.span.end]);
                },
                .erasable_use => {
                    const copy = self.current_copy[self.plan.erasable_uses[operation.index].local];
                    if (copy != no_copy) self.local_copies.items[copy].used = true;
                    try self.append(self.source[operation.span.start..operation.span.end]);
                },
            }
            copied = operation.span.end;
        }
        try self.append(self.source[copied..end]);
    }

    fn beginOrigin(self: *Renderer, expression: ExprId, state: RenderState) RenderError!usize {
        const start = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
        const index = self.origins.items.len;
        try self.origins.append(self.gpa, .{
            .start = start,
            .end = start,
            .template_expr = expression,
            .case_ordinal = state.case,
            .component_ordinal = state.component,
        });
        try self.open_origins.append(self.gpa, index);
        return index;
    }

    fn beginTypeOrigin(self: *Renderer, recipe: token.TokenRange, state: RenderState) RenderError!usize {
        const start = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
        const index = self.origins.items.len;
        try self.origins.append(self.gpa, .{
            .start = start,
            .end = start,
            .template_expr = .none,
            .template_type = recipe,
            .case_ordinal = state.case,
            .component_ordinal = state.component,
        });
        try self.open_origins.append(self.gpa, index);
        return index;
    }

    fn endOrigin(self: *Renderer, index: usize) RenderError!void {
        self.origins.items[index].end = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
        if (self.open_origins.items.len != 0 and self.open_origins.items[self.open_origins.items.len - 1] == index) _ = self.open_origins.pop();
    }

    /// Write a component's type as the target spells it, or a template
    /// argument as the derive does, recording that the text is theirs: a rule
    /// about what a declaration writes holds it where the target or the derive
    /// wrote it, not inside the member it was copied into. It keeps the
    /// template expression of the origin it sits in.
    fn appendCopied(self: *Renderer, text: []const u8, state: RenderState) RenderError!void {
        // Text outside every template expression, such as the member's
        // signature, is the member's whole origin, which the checker reads as
        // copied too.
        if (self.open_origins.items.len == 0 or text.len == 0) return self.append(text);
        const start = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
        try self.append(text);
        const end = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
        const enclosing = self.origins.items[self.open_origins.items[self.open_origins.items.len - 1]];
        try self.origins.append(self.gpa, .{
            .start = start,
            .end = end,
            .template_expr = enclosing.template_expr,
            .template_type = enclosing.template_type,
            .case_ordinal = state.case,
            .component_ordinal = state.component,
            .copied = true,
        });
    }

    fn appendOrdinal(self: *Renderer, value: usize) RenderError!void {
        var buffer: [32]u8 = undefined;
        try self.append(std.fmt.bufPrint(&buffer, "{d}", .{value}) catch return error.Overflow);
    }

    fn fieldsOfCase(self: *const Renderer, case: CaseOrdinal) []const node.Field {
        return switch (self.ast.declTag(self.target)) {
            .struct_, .trait_ => self.ast.declFields(self.target),
            .enum_ => self.ast.variantFields(self.ast.declVariants(self.target)[ordinalIndex(case)]),
            .newtype => &.{},
            else => unreachable,
        };
    }

    fn isTuple(self: *const Renderer) bool {
        if (self.ast.declTag(self.target) != .struct_) return false;
        const fields = self.ast.declFields(self.target);
        return fields.len != 0 and self.ast.tokenTag(fields[0].name) == .int_literal;
    }

    /// Ordinary struct fields are named. Tuple components, variant payloads
    /// and newtype bases are positional.
    fn componentsNamed(self: *const Renderer) bool {
        return self.ast.declTag(self.target) == .trait_ or (self.ast.declTag(self.target) == .struct_ and !self.isTuple());
    }

    fn caseName(self: *const Renderer, case: CaseOrdinal) []const u8 {
        return switch (self.ast.declTag(self.target)) {
            .struct_, .newtype => self.ast.tokenText(self.ast.declName(self.target)),
            // A trait template matches the generated companion, whose name
            // and implementation parameter are supplied by the enclosing impl.
            .trait_ => "Self",
            .enum_ => self.ast.tokenText(self.ast.declVariants(self.target)[ordinalIndex(case)].name),
            else => unreachable,
        };
    }

    /// Renders a case's pattern. Each component binding it writes is an origin of its
    /// own, so a diagnostic about that binding names the component.
    fn renderPattern(
        self: *Renderer,
        expression: ExprId,
        subject: BindingId,
        case: CaseOrdinal,
        bind_components: bool,
    ) RenderError!void {
        if (!self.isTuple()) try self.append(self.caseName(case));
        if (self.componentsNamed()) {
            try self.append(" {");
            for (self.fieldsOfCase(case), 0..) |field, component_index| {
                const component: ComponentOrdinal = @enumFromInt(component_index);
                try self.append(" ");
                try self.append(self.ast.tokenText(field.name));
                try self.append(": ");
                if (bind_components) {
                    try self.appendComponentBinding(expression, subject, case, component);
                } else {
                    try self.append("_");
                }
                try self.append(",");
            }
            try self.append(" }");
        } else {
            const count = try self.componentCount(case);
            if (count == 0) return;
            try self.append("(");
            for (0..count) |component_index| {
                if (component_index != 0) try self.append(", ");
                const component: ComponentOrdinal = @enumFromInt(component_index);
                if (bind_components) {
                    try self.appendComponentBinding(expression, subject, case, component);
                } else {
                    try self.append("_");
                }
            }
            try self.append(")");
        }
    }

    fn appendComponentBinding(self: *Renderer, expression: ExprId, subject: BindingId, case: CaseOrdinal, component: ComponentOrdinal) RenderError!void {
        const origin = try self.beginOrigin(expression, .{ .case = case, .component = component });
        try self.append(try self.binding(subject, case, component));
        try self.endOrigin(origin);
    }

    fn renderCase(self: *Renderer, plan: ReflectedCasePlan, state: RenderState) RenderError!void {
        std.debug.assert(state.case == null and state.component == null);
        try self.append("match ");
        if (self.ast.exprTag(plan.match) == .match_read) try self.append("read ");
        const subject = self.ast.exprSpan(plan.subject);
        try self.renderRange(subject.start, subject.end, .{});
        try self.append(" {\n");
        const case_count = try self.caseCount();
        for (0..case_count) |case_index| {
            const case: CaseOrdinal = @enumFromInt(case_index);
            try self.renderPattern(plan.match, plan.subject_binding, case, true);
            try self.append(" => ");
            const body = self.ast.exprSpan(plan.body);
            const origin = try self.beginOrigin(plan.body, .{ .case = case });
            try self.renderRange(body.start, body.end, .{ .case = case });
            try self.endOrigin(origin);
            try self.append(",\n");
        }
        try self.append("}");
    }

    fn renderSameCase(self: *Renderer, plan: SameCasePlan, state: RenderState) RenderError!void {
        const case = state.case orelse return error.UnsupportedReflectionTarget;
        std.debug.assert(state.component == null);
        try self.append("match ");
        if (self.ast.exprTag(plan.match) == .match_read) try self.append("read ");
        const subject = self.ast.exprSpan(plan.subject);
        try self.renderRange(subject.start, subject.end, state);
        try self.append(" {\n");
        try self.renderPattern(plan.match, plan.subject_binding, case, true);
        try self.append(" => ");
        const same_body = self.ast.exprSpan(plan.same_body);
        const same_origin = try self.beginOrigin(plan.same_body, state);
        try self.renderRange(same_body.start, same_body.end, state);
        try self.endOrigin(same_origin);
        try self.append(",\n");
        if (plan.other_body) |other_body_id| {
            if (try self.caseCount() > 1) {
                try self.append("_ => ");
                const other_body = self.ast.exprSpan(other_body_id);
                const other_origin = try self.beginOrigin(other_body_id, state);
                try self.renderRange(other_body.start, other_body.end, state);
                try self.endOrigin(other_origin);
                try self.append(",\n");
            }
        }
        try self.append("}");
    }

    fn renderLoop(self: *Renderer, plan: ComponentLoopPlan, state: RenderState) RenderError!void {
        const static_cases = plan.kind == .static_cases;
        const parameters = plan.kind == .method_parameters;
        const case: ?CaseOrdinal = switch (plan.kind) {
            .static_cases => blk: {
                if (self.ast.declTag(self.target) != .enum_ or state.case != null) return error.UnsupportedReflectionTarget;
                break :blk null;
            },
            .product_components => blk: {
                switch (self.ast.declTag(self.target)) {
                    .struct_, .newtype, .trait_ => {},
                    else => return error.UnsupportedReflectionTarget,
                }
                break :blk @enumFromInt(0);
            },
            .active_components, .static_components, .method_parameters => state.case orelse return error.ComponentPlaceOutsideLoop,
        };
        std.debug.assert((state.component != null) == parameters);
        const body = self.ast.exprSpan(plan.body);
        const results = if (plan.result != null)
            (self.component_types.result_chains.get(plan.loop) orelse return error.UnsupportedReflectionTarget).at(ordinalIndex(state.component.?))
        else
            &[_]ResultSite{};
        const count = if (static_cases) try self.caseCount() else if (plan.result != null) results.len else if (parameters)
            signatureParameters(self.ast, (try self.componentField(state)).signature, self.excluded_leading).len
        else
            try self.componentCount(case.?);
        const loop_origin = try self.beginOrigin(plan.body, state);
        // A fallible pack must commit each successful transfer before the
        // next expression can leave. Keep the final tuple free of fallible work.
        const staged = plan.packing == .releasing and count > 1;
        const first_binding = self.bindings.items.len;
        if (plan.packing == .none or staged) try self.append("{\n");
        if (plan.packing != .none and count <= 1) try self.append("(");
        for (0..count) |step| {
            const index = if (plan.reversed) count - 1 - step else step;
            const child_state: RenderState = if (static_cases)
                .{ .case = @enumFromInt(index) }
            else if (parameters)
                .{ .case = case, .component = state.component, .parameter = @intCast(index), .result = if (plan.result != null) results[index] else null }
            else
                .{ .case = case, .component = @enumFromInt(index) };
            const child_origin = try self.beginOrigin(plan.body, child_state);
            const part = if (plan.packing == .direct) try self.beginPackedPart(count, step) else null;
            if (staged) {
                const local = try self.freshBinding(plan.loop.index(), ordinalIndex(case.?), ordinalIndex(state.component.?), step, null);
                try self.append(if (step + 1 == count) "let " else "defer let ");
                try self.append(self.bindings.items[local]);
                try self.append(": ");
                try self.appendPackedParameter(child_state, index);
                try self.append(" = ");
            }
            try self.renderRange(body.start, body.end, child_state);
            if (staged) try self.append(";");
            try self.endOrigin(child_origin);
            if (part) |position| {
                try self.endPackedPart(position);
            } else if (plan.packing == .none or staged) try self.append("\n");
        }
        if (staged) {
            for (0..count) |step| {
                const position = try self.beginPackedPart(count, step);
                try self.append(self.bindings.items[first_binding + step]);
                try self.endPackedPart(position);
            }
        }
        if (plan.packing == .none or staged) try self.append("}");
        if (plan.packing != .none and count <= 1) try self.append(")");
        try self.endOrigin(loop_origin);
    }

    fn renderLocal(self: *Renderer, local: LocalRename, state: RenderState) RenderError!void {
        const case = state.case orelse return error.ComponentPlaceOutsideLoop;
        const component = state.component orelse return error.ComponentPlaceOutsideLoop;
        if (local.kind == .field_value or local.kind == .field_binder) {
            try self.append(self.ast.tokenText(local.at));
            try self.append(if (local.kind == .field_value) " = " else ": ");
        }
        if (local.kind == .capture) {
            try self.append(self.ast.tokenText(local.at));
        } else {
            try self.append(try self.binding(local.binding, case, component));
        }
        if (local.kind == .capture) {
            try self.append(" = ");
            if (local.source != .none) {
                try self.append(try self.binding(local.source, case, component));
            } else {
                const span = self.ast.tokenSpan(local.at);
                try self.renderRangeWithLocals(span.start, span.end, state, false);
            }
        }
    }

    fn renderConstruction(self: *Renderer, plan: ConstructionPlan, state: RenderState) RenderError!void {
        const case: CaseOrdinal = switch (plan.selector) {
            .case, .empty_case => state.case orelse return error.UnsupportedReflectionTarget,
            else => @enumFromInt(0),
        };
        if (!plan.selector.admits(self.ast.declTag(self.target))) return error.UnsupportedReflectionTarget;
        if (plan.selector == .empty_case) {
            if (try self.componentCount(case) != 0) {
                self.rejection.* = .{ .field = self.ast.declVariants(self.target)[ordinalIndex(case)].name, .message = .none, .label = .none };
                return error.PayloadCaseValue;
            }
            const origin = try self.beginOrigin(plan.call, .{ .case = case });
            try self.append(self.ast.tokenText(self.ast.declName(self.target)));
            try self.append(".");
            try self.append(self.caseName(case));
            try self.endOrigin(origin);
            return;
        }
        const checked_newtype = plan.selector == .checked_newtype;
        const refined = checked_newtype and self.ast.newtypeRefinement(self.target) != null;
        const origin = try self.beginOrigin(plan.call, .{ .case = case });
        try self.append("{\n");
        const block = self.ast.blockOf(plan.recipe);
        const tokens = self.ast.exprTokens(plan.recipe);
        const start = self.ast.tokenSpan(tokens.start).end;
        const end = self.ast.exprSpan(block.tail).start;
        const count = try self.componentCount(case);
        const struct_target = self.ast.declTag(self.target) == .struct_ or self.ast.declTag(self.target) == .trait_;
        const positional = self.isTuple();
        var closing = tokens.end.index();
        while (closing > tokens.start.index() and self.ast.tokenTag(token.TokenId.at(closing - 1)).isTrivia()) closing -= 1;
        const tail_end = self.ast.exprSpan(block.tail).end;
        const trailing_end = if (closing > tokens.start.index() and self.ast.tokenTag(token.TokenId.at(closing - 1)) == .r_brace)
            self.ast.tokenSpan(token.TokenId.at(closing - 1)).start
        else
            tail_end;
        // Explicitly prioritized components materialize before their peers,
        // preserving declaration order within each partition. The final
        // constructor below always uses the original declaration ordinals.
        const passes: usize = if (plan.first_annotation != null) 2 else 1;
        for (0..passes) |pass| {
            for (0..count) |index| {
                if (plan.first_annotation) |selector| {
                    const range = self.fieldsOfCase(case)[index].annotations;
                    _ = try self.observe(range, selector, false);
                    const prioritized = findAnnotation(self.ast, self.annotation_ids, range, selector) != null;
                    if (prioritized != (pass == 0)) continue;
                }
                const component: ComponentOrdinal = @enumFromInt(index);
                const component_state: RenderState = .{ .case = case, .component = component };
                const component_origin = try self.beginOrigin(plan.recipe, component_state);
                try self.renderRange(start, end, component_state);
                try self.renderRange(tail_end, trailing_end, component_state);
                try self.append("\n");
                try self.endOrigin(component_origin);
            }
        }
        try self.append("let _: () = ");
        const finalization = self.ast.exprSpan(plan.finalization);
        try self.renderRange(finalization.start, finalization.end, .{ .case = case });
        try self.append(";\n");
        if (checked_newtype) {
            if (!refined) {
                // Total nominal construction still answers the prelude's
                // Option. The resolver supplies its declaring module's route
                // when the generated member belongs to a different module.
                if (self.checked_option_qualifier) |qualifier| {
                    try self.append(qualifier);
                    try self.append(".");
                }
                try self.append("Option.Some(");
            }
            try self.append(self.ast.tokenText(self.ast.declName(self.target)));
            try self.append(if (refined) "?(" else "(");
        } else if (positional) {
            try self.append("(");
        } else if (struct_target) {
            try self.append(".{ ");
        } else {
            try self.append(self.ast.tokenText(self.ast.declName(self.target)));
            try self.append(".");
            try self.append(self.caseName(case));
            if (count != 0) try self.append("(");
        }
        for (0..count) |index| {
            const component: ComponentOrdinal = @enumFromInt(index);
            const component_origin = try self.beginOrigin(plan.call, .{ .case = case, .component = component });
            if (index != 0) try self.append(", ");
            if (struct_target and !positional) {
                try self.append(self.ast.tokenText(self.fieldsOfCase(case)[index].name));
                try self.append(" = ");
            }
            try self.append(try self.binding(plan.result, case, component));
            try self.endOrigin(component_origin);
        }
        if (struct_target and !positional) try self.append(" }") else if (count != 0) try self.append(")");
        if (checked_newtype and !refined) try self.append(")");
        try self.append("\n}");
        try self.endOrigin(origin);
    }

    /// The left-associated type fold emits constructor prefixes from the
    /// outside in and components from the inside out. Each component's
    /// spelling is copied once; no intermediate type text is retained.
    fn renderTypeFold(self: *Renderer, plan: TypeFoldPlan) RenderError!void {
        const case: CaseOrdinal = @enumFromInt(0);
        const count = try self.componentCount(case);
        if (count == 0) return error.UnsupportedReflectionTarget;
        const constructor = self.ast.rangeSpan(plan.constructor);
        for (1..count) |step| {
            const component: ComponentOrdinal = @enumFromInt(count - step);
            const state: RenderState = .{ .case = case, .component = component };
            const origin = try self.beginTypeOrigin(plan.constructor, state);
            try self.renderRange(constructor.start, constructor.end, state);
            try self.append("[");
            try self.endOrigin(origin);
        }
        for (0..count) |index| {
            const component: ComponentOrdinal = @enumFromInt(index);
            const state: RenderState = .{ .case = case, .component = component };
            if (index != 0) try self.append(", ");
            const origin = try self.beginTypeOrigin(plan.element, state);
            if (plan.mapper) |mapper| {
                const mapped = self.ast.rangeSpan(mapper);
                try self.renderRange(mapped.start, mapped.end, state);
                try self.append("[");
            }
            if (plan.associated != .none) try self.append("(");
            const at = self.component_types.offsets[0] + index;
            try self.appendCopied(self.component_types.text[at], state);
            if (plan.associated != .none) {
                try self.append(").");
                try self.append(self.ast.tokenText(plan.associated));
            }
            if (plan.mapper != null) try self.append("]");
            try self.endOrigin(origin);
            if (index != 0) try self.append("]");
        }
    }

    /// A step's only input placeholder is its first binding initializer.
    /// Emit the nested prefixes and suffixes in opposite orders. Each recipe
    /// is copied once per component and ordinary lexical scopes own settlement.
    fn renderValueFold(self: *Renderer, plan: ValueFoldPlan, state: RenderState) RenderError!void {
        const case = state.case orelse return error.UnsupportedReflectionTarget;
        const count = try self.componentCount(case);
        if (count == 0) return error.UnsupportedReflectionTarget;
        const step = self.ast.exprSpan(plan.step);
        const input = self.ast.exprSpan(plan.input);
        // The call was an atomic operand in the authored expression. A
        // single-field seed may be a binary or other low-precedence expression.
        // Group the entire expansion to preserve its position as one operand.
        try self.append("(");
        for (1..count) |index| {
            const component: ComponentOrdinal = @enumFromInt(count - index);
            const current: RenderState = .{ .case = case, .component = component };
            const origin = try self.beginOrigin(plan.step, current);
            try self.renderRange(step.start, input.start, current);
            try self.endOrigin(origin);
        }
        const first: RenderState = .{ .case = case, .component = @enumFromInt(0) };
        const seed = self.ast.exprSpan(plan.seed);
        const origin = try self.beginOrigin(plan.seed, first);
        try self.renderRange(seed.start, seed.end, first);
        try self.endOrigin(origin);
        for (1..count) |index| {
            const current: RenderState = .{ .case = case, .component = @enumFromInt(index) };
            const suffix = try self.beginOrigin(plan.step, current);
            try self.renderRange(input.end, step.end, current);
            try self.endOrigin(suffix);
        }
        try self.append(")");
    }

    fn renderPlace(self: *Renderer, plan: ComponentPlacePlan, state: RenderState) RenderError!void {
        const case = state.case orelse return error.ComponentPlaceOutsideLoop;
        const component = state.component orelse return error.ComponentPlaceOutsideLoop;
        const origin = try self.beginOrigin(plan.call, state);
        try self.append(try self.binding(plan.subject_binding, case, component));
        try self.endOrigin(origin);
    }

    fn componentField(self: *const Renderer, state: RenderState) RenderError!node.Field {
        const case = state.case orelse return error.ComponentPlaceOutsideLoop;
        const component = state.component orelse return error.ComponentPlaceOutsideLoop;
        return self.fieldsOfCase(case)[ordinalIndex(component)];
    }

    fn copiedMetadataExpression(self: *Renderer, expression: ExprId, state: RenderState) RenderError!void {
        if (expression == .none) return error.MissingAnnotationValue;
        // Metadata expressions are collected once per derive, deduplicated
        // by typed expression identity and sorted before rendering.
        var lo: usize = 0;
        var hi = self.metadata_expressions.len;
        while (lo < hi) {
            const mid = lo + (hi - lo) / 2;
            const candidate = self.metadata_expressions[mid];
            if (candidate.expression.index() < expression.index()) lo = mid + 1 else hi = mid;
        }
        if (lo == self.metadata_expressions.len or self.metadata_expressions[lo].expression != expression)
            return error.MissingAnnotationValue;
        try self.append("(");
        try self.appendCopied(self.metadata_expressions[lo].text, state);
        try self.append(")");
    }

    fn componentInfo(self: *const Renderer, state: RenderState) RenderError!FieldInfo {
        const case = state.case orelse return error.ComponentPlaceOutsideLoop;
        const component = state.component orelse return error.ComponentPlaceOutsideLoop;
        const at = self.component_types.offsets[ordinalIndex(case)] + ordinalIndex(component);
        return self.component_shapes[at];
    }

    /// A descriptor name is either a field's declared spelling or an
    /// annotation argument written as a name or a string literal.
    fn observeName(self: *Renderer, range: node.AnnotationRange, selector: AnnotationSelector) RenderError!ExprId {
        const value = try self.observe(range, selector, true);
        if (value != .none and self.ast.exprTag(value) == .name_ref) {
            if (self.consumer) |consumer| try consumer.names.put(self.gpa, value, {});
        }
        return value;
    }

    fn annotationParameter(self: *const Renderer, state: RenderState) RenderError!node.Param {
        const field = try self.componentField(state);
        const index = state.parameter orelse return error.UnsupportedReflectionTarget;
        const params = signatureParameters(self.ast, field.signature, self.excluded_leading);
        if (index >= params.len) return error.UnsupportedReflectionTarget;
        return params[index];
    }

    fn annotationAnchor(self: *const Renderer, plan: MetadataPlan, state: RenderState) RenderError!token.TokenId {
        if (plan.product) return self.ast.declName(self.target);
        if (plan.result_site != .none) {
            return (state.result orelse return error.UnsupportedReflectionTarget).name;
        }
        if (plan.parameter_site) return (try self.annotationParameter(state)).name;
        return (try self.componentField(state)).name;
    }

    fn annotationSite(self: *const Renderer, plan: MetadataPlan, state: RenderState) RenderError!node.AnnotationRange {
        if (plan.variant_site) return self.caseAnnotations(state);
        if (plan.result_site != .none) {
            return (state.result orelse return error.UnsupportedReflectionTarget).annotations;
        }
        if (plan.parameter_site) return (try self.annotationParameter(state)).annotations;
        return (try self.componentField(state)).annotations;
    }

    fn parameterText(self: *const Renderer, state: RenderState, kind: MetadataPlan.Kind) RenderError![]const u8 {
        const signature = (try self.componentField(state)).signature;
        const params = signatureParameters(self.ast, signature, self.excluded_leading);
        const index = state.parameter orelse if (params.len == 1) 0 else return error.UnsupportedReflectionTarget;
        return if (kind == .parameter_convention) @tagName(params[index].convention) else self.ast.tokenText(params[index].name);
    }

    fn nameOperand(self: *Renderer, id: ExprId, metadata: []const MetadataPlan, state: RenderState, scratch: *std.ArrayList(u8)) RenderError![]const u8 {
        const operand = self.ast.withoutGroups(id);
        if (descriptorFor(operand, metadata)) |plan| {
            if (plan.kind == .case_name or plan.kind == .case_lower_name) {
                const name = self.caseName(state.case orelse return error.UnsupportedReflectionTarget);
                if (plan.kind == .case_name) return name;
                for (name) |byte| try scratch.append(self.gpa, std.ascii.toLower(byte));
                return scratch.items;
            }
            return self.descriptorName(plan, state, scratch);
        }
        if (!try self.ast.literalText(self.gpa, scratch, operand)) return error.MissingAnnotationValue;
        return scratch.items;
    }

    fn descriptorName(self: *Renderer, plan: MetadataPlan, state: RenderState, scratch: *std.ArrayList(u8)) RenderError![]const u8 {
        if (plan.kind == .parameter_name or plan.kind == .parameter_convention) return self.parameterText(state, plan.kind);
        const field = try self.componentField(state);
        if (plan.kind == .component_name or plan.annotation.declaration == .none) return self.ast.tokenText(field.name);
        const value = try self.observeName(field.annotations, plan.annotation);
        if (value == .none) return error.MissingAnnotationValue;
        if (self.ast.exprTag(value) == .name_ref) return self.ast.tokenText(self.ast.exprMain(value));
        if (self.ast.exprTag(value) != .str_literal or !try self.ast.literalText(self.gpa, scratch, value)) return error.MissingAnnotationValue;
        return scratch.items;
    }

    fn indexFields(self: *Renderer) RenderError!void {
        if (self.field_names.count() == 0) {
            for (self.ast.declFields(self.target)) |field| {
                if (field.name != .none) try self.field_names.put(self.gpa, self.ast.tokenText(field.name), field);
            }
        }
    }

    fn hasField(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!bool {
        try self.indexFields();
        var scratch: std.ArrayList(u8) = .empty;
        defer scratch.deinit(self.gpa);
        const target = self.field_names.get(try self.descriptorName(plan, state, &scratch)) orelse return false;
        const args = self.ast.call(plan.expression).args;
        if (args.len == 1) return true;
        const reverse_lookup = args.len == 3;
        for (selectorList(self.ast, args, 1)) |marker| {
            const declaration = self.annotation_ids.get(self.ast.exprMain(marker)) orelse return error.UnsupportedReflectionTarget;
            const selector: AnnotationSelector = .{ .declaration = declaration };
            if (!reverse_lookup) {
                if (findAnnotation(self.ast, self.annotation_ids, target.annotations, selector) != null) return false;
                continue;
            }
            // A reverse lookup inspects a structural name on the other field.
            // Its own expansion must still consume the referenced metadata.
            for (selectorList(self.ast, args, 2)) |key| {
                const reverse = annotationValue(self.ast, self.annotation_ids, target.annotations, .{
                    .declaration = declaration,
                    .key = self.ast.exprMain(key),
                });
                if (reverse == .none) continue;
                const other = try self.referencedField(reverse, &scratch) orelse continue;
                if (other.name == (try self.componentField(state)).name) return true;
            }
        }
        return !reverse_lookup;
    }

    fn referencedField(self: *Renderer, value: ExprId, scratch: *std.ArrayList(u8)) RenderError!?node.Field {
        if (self.ast.exprTag(value) == .name_ref) return self.field_names.get(self.ast.tokenText(self.ast.exprMain(value)));
        scratch.clearRetainingCapacity();
        if (self.ast.exprTag(value) != .str_literal or !try self.ast.literalText(self.gpa, scratch, value)) return null;
        return self.field_names.get(scratch.items);
    }

    fn commonSource(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!bool {
        try self.indexFields();
        var scratch: std.ArrayList(u8) = .empty;
        defer scratch.deinit(self.gpa);
        const target = self.field_names.get(try self.descriptorName(plan, state, &scratch)) orelse return false;
        const source = try self.componentField(state);
        const graph = try self.field_graphs.getOrPut(self.gpa, plan.expression);
        if (!graph.found_existing) {
            graph.value_ptr.* = .{};
            const args = self.ast.call(plan.expression).args;
            const symmetric = if (args.len == 4) selectorText(self.ast, self.ast.exprMain(args[3])) else "";
            const keys = selectorList(self.ast, args, 2);
            for (selectorList(self.ast, args, 1)) |marker| {
                const declaration = self.annotation_ids.get(self.ast.exprMain(marker)) orelse return error.UnsupportedReflectionTarget;
                for (self.ast.declFields(self.target)) |field| {
                    if (field.name == .none) continue;
                    for (keys) |key| {
                        const selector: AnnotationSelector = .{ .declaration = declaration, .key = self.ast.exprMain(key) };
                        const link = annotationValue(self.ast, self.annotation_ids, field.annotations, selector);
                        if (link == .none) continue;
                        const other = try self.referencedField(link, &scratch) orelse continue;
                        try graph.value_ptr.add(self.gpa, field.name, other.name);
                        if (std.mem.eql(u8, selectorText(self.ast, selector.key), symmetric)) {
                            try graph.value_ptr.add(self.gpa, other.name, field.name);
                        }
                    }
                }
            }
        }
        return graph.value_ptr.commonSource(self.gpa, source.name, target.name);
    }

    fn fieldSpelling(self: *Renderer, name: []const u8, kind: MetadataPlan.Kind, out: *std.ArrayList(u8)) RenderError!void {
        switch (kind) {
            .component_kebab_name => for (name) |byte| try out.append(self.gpa, name_case.kebabByte(byte)),
            .component_camel_name => {
                const spelling = try name_case.camel(self.gpa, name);
                defer self.gpa.free(spelling);
                try out.appendSlice(self.gpa, spelling);
            },
            else => try out.appendSlice(self.gpa, name),
        }
    }

    const ParameterNames = struct {
        ast: *const Ast,
        parameters: []const node.Param,
        exact: bool = false,
    };

    /// Each item is plain text or a complete delimited name. An ordered
    /// prefix of a signature is already unique, so that check needs no map.
    fn uniqueSpans(gpa: std.mem.Allocator, text: []const u8, first: []const u8, last: []const u8, separator: []const u8, suffix: []const u8, expected: ?ParameterNames) RenderError!bool {
        var ordinal: usize = 0;
        var names: std.StringHashMapUnmanaged(void) = .empty;
        defer names.deinit(gpa);
        var items = std.mem.splitSequence(u8, text, separator);
        while (items.next()) |item| {
            if (std.mem.indexOf(u8, item, first) == null and std.mem.indexOf(u8, item, last) == null) continue;
            if (item.len < first.len + last.len or !std.mem.startsWith(u8, item, first) or !std.mem.endsWith(u8, item, last)) return false;
            var name = item[first.len .. item.len - last.len];
            if (suffix.len != 0 and std.mem.endsWith(u8, name, suffix)) {
                if (items.peek() != null) return false;
                name = name[0 .. name.len - suffix.len];
            }
            if (name.len == 0 or std.mem.indexOf(u8, name, first) != null or std.mem.indexOf(u8, name, last) != null) return false;
            if (expected) |signature| {
                if (ordinal >= signature.parameters.len or !std.mem.eql(u8, name, signature.ast.tokenText(signature.parameters[ordinal].name))) return false;
                ordinal += 1;
            } else if ((try names.getOrPut(gpa, name)).found_existing) return false;
        }
        if (expected) |signature| return if (signature.exact) ordinal == signature.parameters.len else ordinal != 0;
        return true;
    }

    /// Validate a single nonempty delimited value. With a separator it
    /// must occupy a whole item, including at the start or end of the text.
    fn matchesSpan(self: *Renderer, plan: MetadataPlan, text: []const u8, state: RenderState) RenderError!bool {
        const parts = self.ast.call(plan.text.span).args;
        var first: std.ArrayList(u8) = .empty;
        defer first.deinit(self.gpa);
        var last: std.ArrayList(u8) = .empty;
        defer last.deinit(self.gpa);
        if (!try self.ast.literalText(self.gpa, &first, parts[0]) or !try self.ast.literalText(self.gpa, &last, parts[1])) return false;
        if (first.items.len == 0 or last.items.len == 0) return false;
        var separator: std.ArrayList(u8) = .empty;
        defer separator.deinit(self.gpa);
        if (plan.text.separator != .none and (!try self.ast.literalText(self.gpa, &separator, plan.text.separator) or separator.items.len == 0)) return false;
        if (plan.text.unique_spans) {
            var suffix: std.ArrayList(u8) = .empty;
            defer suffix.deinit(self.gpa);
            if (plan.text.final_suffix != .none and (!try self.ast.literalText(self.gpa, &suffix, plan.text.final_suffix) or suffix.items.len == 0)) return false;
            var expected: ?ParameterNames = null;
            var selected: std.ArrayList(node.Param) = .empty;
            defer selected.deinit(self.gpa);
            if (plan.text.span_names != .none) {
                const parameters = signatureParameters(self.ast, (try self.componentField(state)).signature, self.excluded_leading);
                if (self.ast.exprTag(plan.text.span_names) == .call) {
                    const markers = selectorList(self.ast, self.ast.call(plan.text.span_names).args, 0);
                    next: for (parameters) |parameter| {
                        for (markers) |marker| {
                            const declaration = self.annotation_ids.get(self.ast.exprMain(marker)) orelse return error.UnsupportedReflectionTarget;
                            if (try self.observesPresence(parameter.annotations, .{ .declaration = declaration })) continue :next;
                        }
                        try selected.append(self.gpa, parameter);
                    }
                    expected = .{ .ast = self.ast, .parameters = selected.items, .exact = true };
                } else expected = .{ .ast = self.ast, .parameters = parameters };
            }
            return uniqueSpans(self.gpa, text, first.items, last.items, separator.items, suffix.items, expected);
        }
        const start = std.mem.indexOf(u8, text, first.items) orelse return false;
        const body = start + first.items.len;
        const end = std.mem.indexOfPos(u8, text, body, last.items) orelse return false;
        const tail = text[end + last.items.len ..];
        if (end == body or std.mem.indexOf(u8, text[0..start], last.items) != null) return false;
        if (std.mem.indexOf(u8, text[body..end], first.items) != null) return false;
        if (std.mem.indexOf(u8, tail, first.items) != null or std.mem.indexOf(u8, tail, last.items) != null) return false;
        if (plan.text.span_name != .none) {
            var spelling: std.ArrayList(u8) = .empty;
            defer spelling.deinit(self.gpa);
            const key = try self.nameOperand(plan.text.span_name, self.plan.metadata, state, &spelling);
            if (!std.mem.eql(u8, key, text[body..end])) return false;
        }
        if (plan.text.separator == .none) return true;
        if (start != 0 and !std.mem.endsWith(u8, text[0..start], separator.items)) return false;
        if (tail.len != 0 and !std.mem.startsWith(u8, tail, separator.items)) return false;
        return std.mem.indexOf(u8, text[body..end], separator.items) == null;
    }

    fn textMatches(self: *Renderer, plan: MetadataPlan, value: ExprId, state: RenderState) RenderError!bool {
        const folded = try constfold.foldConstant(self.gpa, self.ast, self.names, self.folded, value);
        if (folded != .string) return false;
        const text = folded.string;
        const count = std.unicode.utf8CountCodepoints(text) catch return error.MissingAnnotationValue;
        if (count < (plan.text.minimum orelse 0) or count > (plan.text.maximum orelse std.math.maxInt(u32))) return false;
        var scratch: std.ArrayList(u8) = .empty;
        defer scratch.deinit(self.gpa);
        var prefix_len: usize = 0;
        if (plan.text.prefix != .none) {
            const prefixes = try constfold.foldConstant(self.gpa, self.ast, self.names, self.folded, plan.text.prefix);
            if (prefixes == .string) {
                if (!std.mem.startsWith(u8, text, prefixes.string)) return false;
                prefix_len = prefixes.string.len;
            } else {
                if (prefixes != .aggregate) return false;
                const list = self.folded.pool.get(prefixes.aggregate);
                if (list != .array) return false;
                for (list.array) |item| {
                    const prefix = self.folded.pool.get(item);
                    if (prefix == .string and std.mem.startsWith(u8, text, prefix.string)) {
                        prefix_len = @max(prefix_len, prefix.string.len);
                    }
                }
                if (prefix_len == 0) return false;
            }
        }
        if (plan.text.forbid != .none) {
            if (!try self.ast.literalText(self.gpa, &scratch, plan.text.forbid) or std.mem.indexOfAny(u8, text, scratch.items) != null) return false;
        }
        if (plan.text.forbid_after_prefix != .none) {
            scratch.clearRetainingCapacity();
            if (!try self.ast.literalText(self.gpa, &scratch, plan.text.forbid_after_prefix) or std.mem.indexOfAny(u8, text[prefix_len..], scratch.items) != null) return false;
        }
        if (plan.text.alphabet != .none) {
            const alphabet = try constfold.foldConstant(self.gpa, self.ast, self.names, self.folded, plan.text.alphabet);
            if (alphabet != .string or std.mem.indexOfNone(u8, text, alphabet.string) != null) return false;
        }
        if (plan.text.reject_folded != .none) {
            const rejected = try constfold.foldConstant(self.gpa, self.ast, self.names, self.folded, plan.text.reject_folded);
            if (rejected != .aggregate) return false;
            const list = self.folded.pool.get(rejected.aggregate);
            if (list != .array) return false;
            for (list.array) |item| {
                const spelling = self.folded.pool.get(item);
                if (spelling != .string or std.ascii.eqlIgnoreCase(text, spelling.string)) return false;
            }
        }
        if (plan.text.span != .none and !try self.matchesSpan(plan, text, state)) return false;
        if (plan.text.reject_parts != .none) {
            for (self.ast.call(plan.text.reject_parts).args) |literal| {
                scratch.clearRetainingCapacity();
                if (!try self.ast.literalText(self.gpa, &scratch, literal) or std.mem.indexOf(u8, text, scratch.items) != null) return false;
            }
        }
        if (plan.text.reject_suffixes != .none) {
            for (self.ast.call(plan.text.reject_suffixes).args) |literal| {
                scratch.clearRetainingCapacity();
                if (!try self.ast.literalText(self.gpa, &scratch, literal) or std.mem.endsWith(u8, text, scratch.items)) return false;
            }
        }
        if (plan.text.reject != .none) {
            for (self.ast.call(plan.text.reject).args) |literal| {
                scratch.clearRetainingCapacity();
                if (!try self.ast.literalText(self.gpa, &scratch, literal) or std.mem.eql(u8, text, scratch.items)) return false;
            }
        }
        return true;
    }

    fn requireText(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!void {
        const range = if (plan.product) self.ast.declAnnotationRange(self.target) else try self.annotationSite(plan, state);
        const value = try self.observe(range, plan.annotation, true);
        if (value == .none) {
            const args = self.ast.call(plan.expression).args;
            self.rejection.* = .{
                .field = try self.annotationAnchor(plan, state),
                .message = args[1],
                .label = args[2],
            };
            return error.ComponentRequirementFailed;
        }
        const values = if (self.ast.exprTag(value) == .array_literal) self.ast.call(value).args else &[_]ExprId{value};
        for (values) |entry| {
            const item = if (plan.text.element) |index| selected: {
                if (self.ast.exprTag(entry) != .tuple_literal or index >= self.ast.call(entry).args.len) return error.MissingAnnotationValue;
                break :selected self.ast.call(entry).args[index];
            } else entry;
            if (try self.textMatches(plan, item, state)) continue;
            const args = self.ast.call(plan.expression).args;
            self.rejection.* = .{ .field = .none, .value = item, .message = args[1], .label = args[2] };
            return error.ComponentRequirementFailed;
        }
    }

    fn requireUnique(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!void {
        const field = try self.componentField(state);
        if (plan.uniqueness.transform == .parameter_name) {
            return self.addName(plan, field, .none, try self.parameterText(state, .parameter_name));
        }
        if (plan.uniqueness.fixed != .none) {
            var text: std.ArrayList(u8) = .empty;
            defer text.deinit(self.gpa);
            if (!try self.ast.literalText(self.gpa, &text, plan.uniqueness.fixed)) return error.MissingAnnotationValue;
            return self.addName(plan, field, .none, text.items);
        }
        const value = if (plan.annotation.declaration == .none)
            ExprId.none
        else if (plan.uniqueness.transform == .component_annotation_name)
            try self.observeName(field.annotations, plan.annotation)
        else
            try self.observe(try self.annotationSite(plan, state), plan.annotation, true);
        if (value == .none and plan.annotation.declaration != .none) return error.MissingAnnotationValue;
        const values = if (value != .none and self.ast.exprTag(value) == .array_literal) self.ast.call(value).args else &[_]ExprId{value};
        for (values) |entry| {
            const item = if (plan.uniqueness.element) |index| selected: {
                if (entry == .none or self.ast.exprTag(entry) != .tuple_literal) return error.MissingAnnotationValue;
                const elements = self.ast.call(entry).args;
                if (index >= elements.len) return error.MissingAnnotationValue;
                break :selected elements[index];
            } else entry;
            if (item == .none) {
                try self.addName(plan, field, item, self.ast.tokenText(field.name));
            } else if (plan.uniqueness.transform == .component_annotation_name and self.ast.exprTag(item) == .name_ref) {
                try self.addName(plan, field, item, self.ast.tokenText(self.ast.exprMain(item)));
            } else {
                // A value selector reads the same constant the generated member
                // will use. Only an explicit name selector reads an identifier.
                const folded = try constfold.foldConstant(self.gpa, self.ast, self.names, self.folded, item);
                if (folded == .string) {
                    try self.addName(plan, field, item, folded.string);
                } else if (folded == .aggregate and self.folded.pool.get(folded.aggregate) == .array) {
                    for (self.folded.pool.get(folded.aggregate).array) |element| {
                        const entry_value = self.folded.pool.get(element);
                        if (entry_value != .string) return self.rejectName(plan, field, item);
                        try self.addName(plan, field, item, entry_value.string);
                    }
                } else return self.rejectName(plan, field, item);
            }
        }
    }

    fn rejectName(self: *Renderer, plan: MetadataPlan, field: node.Field, item: ExprId) RenderError {
        const args = self.ast.call(plan.expression).args;
        self.rejection.* = .{
            .field = field.name,
            .value = item,
            .message = args[1],
            .label = args[2],
            .unresolved_name = true,
        };
        return error.ComponentRequirementFailed;
    }

    // Compare names by the text outside delimited spans. The library
    // selects the delimiters and any significant suffix within a span.
    fn projectName(self: *Renderer, projection: MetadataPlan, text: []const u8, out: *std.ArrayList(u8)) RenderError!void {
        const parts = self.ast.call(projection.uniqueness.delimiters).args;
        var start: std.ArrayList(u8) = .empty;
        defer start.deinit(self.gpa);
        var end: std.ArrayList(u8) = .empty;
        defer end.deinit(self.gpa);
        var suffix: std.ArrayList(u8) = .empty;
        defer suffix.deinit(self.gpa);
        if (!try self.ast.literalText(self.gpa, &start, parts[0]) or !try self.ast.literalText(self.gpa, &end, parts[1])) return error.MissingAnnotationValue;
        if (start.items.len == 0 or end.items.len == 0) return error.MissingAnnotationValue;
        if (projection.uniqueness.preserve_suffix != .none and !try self.ast.literalText(self.gpa, &suffix, projection.uniqueness.preserve_suffix)) return error.MissingAnnotationValue;
        var remaining = text;
        while (std.mem.indexOf(u8, remaining, start.items)) |left| {
            const body = left + start.items.len;
            const right = std.mem.indexOfPos(u8, remaining, body, end.items) orelse break;
            try out.appendSlice(self.gpa, remaining[0..body]);
            if (std.mem.endsWith(u8, remaining[body..right], suffix.items)) try out.appendSlice(self.gpa, suffix.items);
            try out.appendSlice(self.gpa, end.items);
            remaining = remaining[right + end.items.len ..];
        }
        try out.appendSlice(self.gpa, remaining);
    }

    fn addName(self: *Renderer, plan: MetadataPlan, field: node.Field, item: ExprId, text: []const u8) RenderError!void {
        var name: std.ArrayList(u8) = .empty;
        defer name.deinit(self.gpa);
        // Group identifiers cannot contain NUL, so keys may contain NUL.
        try name.appendSlice(self.gpa, selectorText(self.ast, plan.uniqueness.group));
        if (plan.uniqueness.method_scope) {
            try name.append(self.gpa, 0);
            try name.appendSlice(self.gpa, self.ast.tokenText(field.name));
        }
        try name.append(self.gpa, 0);
        const spelling = name.items.len;
        if (plan.uniqueness.prefix != .none and !try self.ast.literalText(self.gpa, &name, plan.uniqueness.prefix)) return error.MissingAnnotationValue;
        if (plan.uniqueness.delimiters != .none) {
            try self.projectName(plan, text, &name);
        } else {
            try self.fieldSpelling(text, plan.uniqueness.transform, &name);
        }
        if (plan.uniqueness.folded) {
            for (name.items[spelling..]) |*byte| byte.* = std.ascii.toLower(byte.*);
        }
        const args = self.ast.call(plan.expression).args;
        const rank = plan.uniqueness.rank;
        if (self.unique_names.getPtr(name.items)) |previous| {
            if (rank != null and rank.? >= previous.*) {
                previous.* = rank.?;
                try self.schemas.add(self.schema_key, .{
                    .source = field.name,
                    .name = name.items,
                    .message = args[1],
                    .nested = plan.uniqueness.nested,
                    .rank = rank,
                });
                return;
            }
            self.rejection.* = .{
                .field = field.name,
                .value = item,
                .message = args[1],
                .label = args[2],
                .duplicate = try self.gpa.dupe(u8, name.items[spelling..]),
            };
            return error.ComponentRequirementFailed;
        }
        // Once inserted, the member owns this key even if the schema
        // contribution fails. The index makes its own arena-backed copy.
        const owned = inserted: {
            const key = try name.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(key);
            try self.unique_names.put(self.gpa, key, rank orelse 0);
            break :inserted key;
        };
        try self.schemas.add(self.schema_key, .{
            .source = if (item == .none) field.name else self.ast.exprMain(item),
            .name = owned,
            .message = args[1],
            .nested = plan.uniqueness.nested,
            .rank = rank,
        });
    }

    // Defer comparisons whose ordering depends on the eventual type to
    // the typed expression. Never decide equality from rounding alone.
    fn literalNumber(self: *Renderer, value: ExprId) ?f64 {
        if (value == .none) return null;
        return switch (self.ast.exprTag(value)) {
            .grouped => self.literalNumber(self.ast.unaryOperand(value)),
            .negate => if (self.literalNumber(self.ast.unaryOperand(value))) |number| -number else null,
            .int_literal => blk: {
                // A wider value or unsupported spelling is left to ordinary
                // typed checking rather than estimated as a numeric bound.
                const number = std.fmt.parseInt(i128, self.ast.tokenText(self.ast.exprMain(value)), 0) catch break :blk null;
                break :blk @floatFromInt(number);
            },
            .float_literal => std.fmt.parseFloat(f64, self.ast.tokenText(self.ast.exprMain(value))) catch null,
            else => null,
        };
    }

    fn ordered(self: *Renderer, a: ExprId, b: ExprId, strict: bool) RenderError!bool {
        if (a == .none or b == .none) return true;
        const left_value = try constfold.foldConstant(self.gpa, self.ast, self.names, self.folded, a);
        const right_value = try constfold.foldConstant(self.gpa, self.ast, self.names, self.folded, b);
        if (left_value == .integer and right_value == .integer) {
            return if (strict) left_value.integer < right_value.integer else left_value.integer <= right_value.integer;
        }

        if (left_value == .floating and right_value == .floating) {
            const left: f64 = @bitCast(left_value.floating);
            const right: f64 = @bitCast(right_value.floating);
            return if (strict) left < right else left <= right;
        }

        // Float widths may still depend on the generated call. Only decide
        // at expansion when the two possible widths give the same order.
        const left = if (left_value == .floating) @as(f64, @bitCast(left_value.floating)) else self.literalNumber(a) orelse return true;
        const right = if (right_value == .floating) @as(f64, @bitCast(right_value.floating)) else self.literalNumber(b) orelse return true;
        if (!std.math.isFinite(left) or !std.math.isFinite(right)) return true;
        const wide = std.math.order(left, right);
        const narrow_left = if (left_value == .floating) left else @as(f64, @as(f32, @floatCast(left)));
        const narrow_right = if (right_value == .floating) right else @as(f64, @as(f32, @floatCast(right)));
        const narrow = std.math.order(narrow_left, narrow_right);
        if (wide != narrow) return true;
        return wide != .gt and !(strict and wide == .eq and (left_value == .floating or right_value == .floating or self.identicalLiteral(a, b)));
    }

    fn identicalLiteral(self: *Renderer, a: ExprId, b: ExprId) bool {
        if (a == .none or b == .none) return false;
        const tag = self.ast.exprTag(a);
        if (tag != self.ast.exprTag(b)) return false;
        return switch (tag) {
            .grouped, .negate => self.identicalLiteral(self.ast.unaryOperand(a), self.ast.unaryOperand(b)),
            .int_literal, .float_literal => std.mem.eql(u8, self.ast.tokenText(self.ast.exprMain(a)), self.ast.tokenText(self.ast.exprMain(b))),
            else => false,
        };
    }

    fn observe(self: *Renderer, range: node.AnnotationRange, selector: AnnotationSelector, read_value: bool) RenderError!ExprId {
        const value = annotationValue(self.ast, self.annotation_ids, range, selector);
        if (self.consumer) |consumer| {
            if (findAnnotation(self.ast, self.annotation_ids, range, selector)) |site| {
                try consumer.sites.put(self.gpa, site.namespace, {});
                if (value != .none and (read_value or selector.key != .none))
                    try consumer.arguments.put(self.gpa, value, {});
            }
        }
        return value;
    }

    fn selectedValue(self: *Renderer, state: RenderState, selector: AnnotationSelector) RenderError!ExprId {
        const field = try self.componentField(state);
        if (selector.declaration != .none) return self.observe(field.annotations, selector, true);
        if (self.consumer) |consumer| {
            if (field.default_value != .none) try consumer.defaults.put(self.gpa, field.default_value, {});
        }
        return field.default_value;
    }

    fn observesPresence(self: *Renderer, range: node.AnnotationRange, selector: AnnotationSelector) RenderError!bool {
        _ = try self.observe(range, selector, false);
        return annotationPresent(self.ast, self.annotation_ids, range, selector);
    }

    fn hasAnnotation(self: *Renderer, plan: MetadataPlan, range: node.AnnotationRange) RenderError!bool {
        if (plan.annotation.declaration != .none) return self.observesPresence(range, plan.annotation);
        const args = self.ast.call(plan.expression).args;
        for (selectorList(self.ast, args, 0)) |marker| {
            const declaration = self.annotation_ids.get(self.ast.exprMain(marker)) orelse return error.UnsupportedReflectionTarget;
            if (args.len == 1) {
                if (try self.observesPresence(range, .{ .declaration = declaration })) return true;
            } else {
                for (selectorList(self.ast, args, 1)) |key| {
                    if (try self.observesPresence(range, .{ .declaration = declaration, .key = self.ast.exprMain(key) })) return true;
                }
            }
        }
        return false;
    }

    fn metadataNumber(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!u64 {
        const ast = self.ast;
        return switch (plan.kind) {
            .component_payloadless_enum => @intFromBool(switch ((try self.componentInfo(state)).shape) {
                .payloadless_enum, .optional_choice => true,
                else => false,
            }),
            .component_type_head => @intFromBool((try self.componentInfo(state)).decl == plan.type_head),
            .component_argument_head => @intFromBool((try self.componentInfo(state)).argument_decl == plan.type_head),
            .component_boolean => @intFromBool((try self.componentInfo(state)).shape == .boolean),
            .component_optional => @intFromBool(switch ((try self.componentInfo(state)).shape) {
                .optional, .optional_choice => true,
                else => false,
            }),
            .component_is_constant => constant: {
                const value = try self.selectedValue(state, plan.annotation);
                if (value == .none) break :constant 0;
                const folded = try constfold.foldConstant(self.gpa, ast, self.names, self.folded, value);
                break :constant @intFromBool(folded.checked() != null);
            },
            .component_finite => finite: {
                const value = try self.selectedValue(state, plan.annotation);
                const number = self.literalNumber(value) orelse break :finite 1;
                break :finite @intFromBool(std.math.isFinite(number));
            },
            .component_ordered => ordered: {
                const left = try self.selectedValue(state, plan.annotation);
                const right = try self.selectedValue(state, plan.other);
                break :ordered @intFromBool(try self.ordered(left, right, plan.strict));
            },
            .component_matches_literal => matched: {
                const value = if (plan.result_site != .none)
                    try self.observe(try self.annotationSite(plan, state), plan.annotation, true)
                else
                    try self.selectedValue(state, plan.annotation);
                if (value == .none) break :matched 0;
                const expected = ast.call(plan.expression).args[1];
                if (ast.exprTag(expected) == .bool_literal or ast.exprTag(expected) == .int_literal) {
                    const folded = try constfold.foldConstant(self.gpa, ast, self.names, self.folded, value);
                    if (ast.exprTag(expected) == .bool_literal)
                        break :matched @intFromBool(folded == .truth and folded.truth == ast.boolIsTrue(expected));
                    const literal = integerLiteral(ast, expected) orelse return error.UnsupportedReflectionTarget;
                    break :matched @intFromBool(folded == .integer and folded.integer == literal);
                }
                break :matched @intFromBool(ast.exprTag(value) == ast.exprTag(expected) and
                    std.mem.eql(u8, ast.tokenText(ast.exprMain(value)), ast.tokenText(ast.exprMain(expected))));
            },
            .component_has_default => @intFromBool((try self.componentField(state)).default_value != .none),
            .component_has_annotation => found: {
                if (plan.across_parameters) {
                    const signature = (try self.componentField(state)).signature;
                    for (signatureParameters(ast, signature, self.excluded_leading)) |parameter| {
                        if (try self.hasAnnotation(plan, parameter.annotations)) break :found 1;
                    }
                    break :found 0;
                }
                break :found @intFromBool(try self.hasAnnotation(plan, try self.annotationSite(plan, state)));
            },
            .component_annotation_count => count: {
                const range = try self.annotationSite(plan, state);
                _ = try self.observe(range, plan.annotation, true);
                break :count annotationCount(ast, self.annotation_ids, range, plan.annotation);
            },
            .product_has_field => @intFromBool(try self.hasField(plan, state)),
            .product_common_source => @intFromBool(try self.commonSource(plan, state)),
            .product_has_annotation => @intFromBool(try self.hasAnnotation(plan, ast.declAnnotationRange(self.target))),
            .product_annotation_count => count: {
                const range = ast.declAnnotationRange(self.target);
                _ = try self.observe(range, plan.annotation, true);
                break :count annotationCount(ast, self.annotation_ids, range, plan.annotation);
            },
            else => error.UnsupportedReflectionTarget,
        };
    }

    fn beginPackedPart(self: *Renderer, count: usize, index: usize) RenderError!PackedPosition {
        const position = PackedPosition.of(count, index);
        if (index != 0) try self.append(", ");
        for (0..position.opens) |_| try self.append("(");
        return position;
    }

    fn endPackedPart(self: *Renderer, position: PackedPosition) RenderError!void {
        for (0..position.closes) |_| try self.append(")");
    }

    fn appendPackedParameter(self: *Renderer, state: RenderState, index: usize) RenderError!void {
        const case = state.case orelse return error.UnsupportedReflectionTarget;
        const component = state.component orelse return error.ComponentPlaceOutsideLoop;
        const at = self.component_types.offsets[ordinalIndex(case)] + ordinalIndex(component);
        try self.appendCopied(self.component_types.parameter(at, index), state);
    }

    fn appendPackedInput(self: *Renderer, state: RenderState) RenderError!void {
        const count = signatureParameters(self.ast, (try self.componentField(state)).signature, self.excluded_leading).len;
        if (count == 0) try self.append("()");
        for (0..count) |index| {
            const position = try self.beginPackedPart(count, index);
            try self.appendPackedParameter(state, index);
            try self.endPackedPart(position);
        }
    }

    fn renderPackedValue(self: *Renderer, subject: ExprId, state: RenderState, index: usize, count: usize) RenderError!void {
        const span = self.ast.exprSpan(subject);
        try self.renderRange(span.start, span.end, state);
        if (count > 1) {
            const position = PackedPosition.of(count, index);
            for (position.path[0..position.depth]) |field| {
                try self.append(".");
                try self.appendOrdinal(field);
            }
        }
    }

    fn renderMetadata(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!void {
        const origin = try self.beginOrigin(plan.expression, state);
        switch (plan.kind) {
            .case_name, .case_lower_name, .case_documentation, .component_name, .component_kebab_name, .component_camel_name, .component_documentation, .product_documentation => {
                try self.append("\"");
                try self.appendMetadataText(plan.kind, state);
                try self.append("\"");
            },
            .case_ordinal, .component_count, .component_ordinal => {
                try self.append("UInt64(");
                try self.appendMetadataText(plan.kind, state);
                try self.append(")");
            },
            .components_named => try self.appendMetadataText(plan.kind, state),
            .parameter_count => {
                const signature = (try self.componentField(state)).signature;
                try self.append("UInt64(");
                try self.appendOrdinal(signatureParameters(self.ast, signature, self.excluded_leading).len);
                try self.append(")");
            },
            .parameter_name, .parameter_convention => {
                try self.append("\"");
                try self.append(try self.parameterText(state, plan.kind));
                try self.append("\"");
            },
            .parameter_value, .invoke => {
                const field = try self.componentField(state);
                const parameters = signatureParameters(self.ast, field.signature, self.excluded_leading);
                const count = parameters.len;
                const args = self.ast.call(plan.expression).args;
                if (plan.kind == .parameter_value) {
                    const index = state.parameter orelse return error.UnsupportedReflectionTarget;
                    try self.renderPackedValue(args[0], state, index, count);
                } else {
                    // Check the complete input before selecting individual
                    // places. A tuple with trailing fields is not a signature.
                    try self.append("{ let _: borrow ");
                    try self.appendPackedInput(state);
                    try self.append(" = borrow ");
                    try self.renderPackedValue(args[0], state, 0, 0);
                    try self.append("; ");
                    try self.append("LineaImplementation.");
                    try self.append(self.ast.tokenText(field.name));
                    try self.append("(");
                    if (args.len == 2) {
                        const prefix = self.ast.exprSpan(args[1]);
                        try self.renderRange(prefix.start, prefix.end, state);
                    }
                    for (0..count) |index| {
                        if (index != 0 or args.len == 2) try self.append(", ");
                        if (parameters[index].convention == .inout) try self.append("&");
                        try self.renderPackedValue(args[0], state, index, count);
                    }
                    try self.append(")");
                    try self.append(" }");
                }
            },
            .projected => {
                const value = self.ast.call(plan.expression).args[1];
                const subject = self.ast.exprSpan(value);
                try self.append("{ let projected: ");
                if (self.ast.exprTag(self.ast.withoutGroups(value)) == .borrow) try self.append("borrow ");
                try self.append(self.ast.tokenText(self.ast.declName(self.target)));
                try self.append(self.ast.tokenText(self.ast.declName(plan.type_head)));
                if (!plan.signature_only) try self.append("[LineaImplementation]");
                try self.append(" = ");
                try self.renderRange(subject.start, subject.end, state);
                try self.append("; projected");
                if (!plan.product) {
                    try self.append(".");
                    try self.append(self.ast.tokenText((try self.componentField(state)).name));
                }
                try self.append(" }");
            },
            .component_implementation => {
                try self.append("LineaImplementation.");
                try self.append(self.ast.tokenText((try self.componentField(state)).name));
            },
            .case_has_annotation => try self.append(if (try self.caseHasAnnotation(plan, state)) "true" else "false"),
            .case_interpolate => try self.renderInterpolation(plan, state),
            .component_include => {
                try self.schemas.include(self.schema_key, (try self.componentField(state)).name, (try self.componentInfo(state)).decl);
                try self.append("{}");
            },
            .component_unique => {
                try self.requireUnique(plan, state);
                try self.append("{}");
            },
            .require_text => {
                try self.requireText(plan, state);
                try self.append("{}");
            },
            .component_requirement => {
                const args = self.ast.call(plan.expression).args;
                if (!try self.evaluateCondition(args[0], plan.requirement, state)) {
                    const field = if (plan.product) null else try self.componentField(state);
                    const range = if (field != null) try self.annotationSite(plan, state) else self.ast.declAnnotationRange(self.target);
                    const anchor = if (field != null) try self.annotationAnchor(plan, state) else if (state.case != null and self.ast.declTag(self.target) == .enum_)
                        self.ast.declVariants(self.target)[ordinalIndex(state.case.?)].name
                    else
                        self.ast.declName(self.target);
                    self.rejection.* = .{
                        .field = anchor,
                        .value = if (plan.anchor_default) field.?.default_value else if (plan.annotation.declaration != .none) annotationValue(self.ast, self.annotation_ids, range, plan.annotation) else .none,
                        .message = args[1],
                        .label = args[2],
                    };
                    return error.ComponentRequirementFailed;
                }
                // A leading parenthesis could continue the line above.
                try self.append("{}");
            },
            .component_default => try self.copiedMetadataExpression(try self.selectedValue(state, plan.annotation), state),
            .component_annotation => try self.copiedMetadataExpression(try self.observe(try self.annotationSite(plan, state), plan.annotation, true), state),
            .component_annotation_name => {
                const value = try self.observeName((try self.componentField(state)).annotations, plan.annotation);
                if (value == .none) return error.MissingAnnotationValue;
                switch (self.ast.exprTag(value)) {
                    .name_ref => {
                        try self.append("\"");
                        try self.append(self.ast.tokenText(self.ast.exprMain(value)));
                        try self.append("\"");
                    },
                    .str_literal => try self.append(self.ast.tokenText(self.ast.exprMain(value))),
                    else => return error.MissingAnnotationValue,
                }
            },
            .product_exclude_bounds => try self.append("{}"),
            .product_annotation => try self.copiedMetadataExpression(try self.observe(self.ast.declAnnotationRange(self.target), plan.annotation, true), state),
            .component_finite, .component_is_constant, .component_ordered, .component_matches_literal, .component_has_default, .component_has_annotation, .product_has_annotation, .product_has_field, .product_common_source, .component_payloadless_enum, .component_boolean, .component_type_head, .component_argument_head, .component_optional => try self.append(if (try self.metadataNumber(plan, state) != 0) "true" else "false"),
            .component_annotation_count, .product_annotation_count => {
                try self.append("UInt64(");
                try self.appendOrdinal(@intCast(try self.metadataNumber(plan, state)));
                try self.append(")");
            },
        }
        try self.endOrigin(origin);
    }

    /// The value a descriptor stands for in this case and component, written
    /// as `Display` writes it: a name as its text, a number in decimal, and a
    /// `Bool` as `true` or `false`. Documentation is escaped as literal
    /// syntax, including braces when the descriptor was interpolated.
    fn appendMetadataText(self: *Renderer, kind: MetadataPlan.Kind, state: RenderState) RenderError!void {
        if (kind == .product_documentation) {
            var first = self.ast.declMain(self.target);
            for (self.ast.declAttributeGroups(self.target)) |group| {
                if (group.at != .none and group.at.index() < first.index()) first = group.at;
            }
            const range = self.ast.declAnnotationRange(self.target);
            for (self.ast.annotations[range.start..range.end]) |annotation| {
                if (annotation.tokens.len() != 0 and annotation.tokens.start.index() < first.index()) first = annotation.tokens.start;
            }
            return self.appendDocumentation(first);
        }
        const case = state.case orelse return error.UnsupportedReflectionTarget;
        switch (kind) {
            .parameter_value, .invoke, .projected, .parameter_count, .parameter_name, .parameter_convention, .component_implementation, .case_has_annotation => return error.UnsupportedReflectionTarget,
            .product_documentation, .component_payloadless_enum, .component_boolean, .component_type_head, .component_argument_head, .component_optional, .case_interpolate, .component_default, .component_annotation, .component_annotation_name, .component_requirement, .require_text, .component_unique, .component_include, .product_exclude_bounds, .product_annotation, .component_finite, .component_is_constant, .component_ordered, .component_matches_literal, .component_has_default, .component_has_annotation, .component_annotation_count, .product_has_annotation, .product_has_field, .product_common_source, .product_annotation_count => return error.UnsupportedReflectionTarget,
            .case_name => try self.append(self.caseName(case)),
            .case_lower_name => for (self.caseName(case)) |byte| try self.append(&.{std.ascii.toLower(byte)}),
            .case_documentation => {
                if (self.ast.declTag(self.target) != .enum_) return error.UnsupportedReflectionTarget;
                const variant = self.ast.declVariants(self.target)[ordinalIndex(case)];
                const annotations = self.ast.siteAnnotations(variant.annotations);
                const documentation_at = if (annotations.len == 0) variant.name else annotations[0].tokens.start;
                try self.appendDocumentation(documentation_at);
            },
            .case_ordinal => try self.appendOrdinal(ordinalIndex(case)),
            .components_named => try self.append(if (self.componentsNamed()) "true" else "false"),
            .component_count => try self.appendOrdinal(try self.componentCount(case)),
            .component_name, .component_kebab_name, .component_camel_name => {
                const component = state.component orelse return error.ComponentPlaceOutsideLoop;
                if (self.componentsNamed()) {
                    const name = self.ast.tokenText(self.fieldsOfCase(case)[ordinalIndex(component)].name);
                    var spelling: std.ArrayList(u8) = .empty;
                    defer spelling.deinit(self.gpa);
                    try self.fieldSpelling(name, kind, &spelling);
                    try self.append(spelling.items);
                } else {
                    try self.appendOrdinal(ordinalIndex(component));
                }
            },
            .component_documentation => {
                const component = state.component orelse return error.ComponentPlaceOutsideLoop;
                if (self.componentsNamed()) {
                    const field = self.fieldsOfCase(case)[ordinalIndex(component)];
                    var first = field.name;
                    for (self.ast.annotations[field.annotations.start..field.annotations.end]) |annotation| {
                        if (annotation.tokens.len() != 0 and annotation.tokens.start.index() < first.index()) first = annotation.tokens.start;
                    }
                    try self.appendDocumentation(first);
                }
            },
            .component_ordinal => try self.appendOrdinal(try state.ordinal()),
        }
    }

    fn caseAnnotations(self: *const Renderer, state: RenderState) node.AnnotationRange {
        if (self.ast.declTag(self.target) != .enum_ or state.case == null) return .empty;
        return self.ast.declVariants(self.target)[ordinalIndex(state.case.?)].annotations;
    }

    fn caseHasAnnotation(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!bool {
        const range = self.caseAnnotations(state);
        _ = try self.observe(range, plan.annotation, false);
        return annotationPresent(self.ast, self.annotation_ids, range, plan.annotation);
    }

    /// Copy the user's literal, replacing each admitted ordinal with the
    /// already bound payload place. Escapes and format specs remain the
    /// ordinary interpolation syntax and are checked by the normal checker.
    fn renderInterpolation(self: *Renderer, plan: MetadataPlan, state: RenderState) RenderError!void {
        const case = state.case orelse return error.UnsupportedReflectionTarget;
        const subject = plan.subject;
        const expression = try self.observe(self.caseAnnotations(state), plan.annotation, true);
        if (expression == .none) return self.append("\"\"");
        const span = self.ast.exprSpan(expression);
        const source = self.ast.partOf(self.ast.exprMain(expression)).source;
        if (self.ast.exprTag(expression) == .str_literal) return self.append(source[span.start..span.end]);
        if (self.ast.exprTag(expression) != .interp) return self.copiedMetadataExpression(expression, state);
        const pieces = self.ast.interpolation(expression).pieces;
        // A malformed annotation is already diagnosed at its source. Do not
        // emit arbitrary expressions or a dangling generated binder.
        for (pieces, 0..) |piece, i| {
            if (i % 2 == 0) continue;
            const ordinal = decimalOrdinal(self.ast, piece) orelse return self.append("\"\"");
            if (ordinal >= try self.componentCount(case)) return self.append("\"\"");
        }
        var copied = span.start;
        for (pieces, 0..) |piece, i| {
            if (i % 2 == 0) continue;
            const ordinal = decimalOrdinal(self.ast, piece).?;
            const hole = self.ast.exprSpan(piece);
            const component: ComponentOrdinal = @enumFromInt(ordinal);
            try self.append(source[copied..hole.start]);
            try self.append(try self.binding(subject, case, component));
            copied = hole.end;
        }
        try self.append(source[copied..span.end]);
    }

    fn appendDocumentation(self: *Renderer, name: token.TokenId) RenderError!void {
        if (name == .none) return;
        const comments = self.ast.documentationBefore(name);
        const part = self.ast.partOf(name);
        for (comments.start.index()..comments.end.index()) |ordinal| {
            if (ordinal != comments.start.index()) try self.append("\\n");
            const comment = self.ast.tokenSpan(token.TokenId.at(@intCast(ordinal))).slice(part.source);
            // The token range contains only admitted documentation comments.
            try self.appendLiteralText(literal_text.documentationLine(comment).?);
        }
    }

    fn appendLiteralText(self: *Renderer, text: []const u8) RenderError!void {
        const hex = "0123456789abcdef";
        for (text) |byte| switch (byte) {
            '\n' => try self.append("\\n"),
            '\r' => try self.append("\\r"),
            '\t' => try self.append("\\t"),
            0 => try self.append("\\0"),
            '\\' => try self.append("\\\\"),
            '"' => try self.append(&.{ '\\', '"' }),
            '{' => try self.append("{{"),
            '}' => try self.append("}}"),
            1...8, 11, 12, 14...31, 127 => try self.append(&.{ '\\', 'u', '{', hex[byte >> 4], hex[byte & 15], '}' }),
            else => try self.append(&.{byte}),
        };
    }

    /// Writes an interpolated literal of descriptors as one plain literal.
    /// The text between values is copied as written, escapes and doubled
    /// braces included, so it means in the plain literal what it meant in the
    /// interpolated one.
    fn renderText(self: *Renderer, plan: TextPlan, state: RenderState) RenderError!void {
        const origin = try self.beginOrigin(plan.literal, state);
        const pieces = self.ast.interpolation(plan.literal).pieces;
        try self.append("\"");
        for (pieces, 0..) |piece, i| {
            if (i % 2 == 1) {
                try self.appendMetadataText(self.plan.metadata[plan.metadata_start + i / 2].kind, state);
                continue;
            }
            // `"a{`, `}b{` and `}c"` each carry one delimiter byte at either end.
            const written = self.ast.tokenText(self.ast.exprMain(piece));
            try self.append(written[1 .. written.len - 1]);
        }
        try self.append("\"");
        try self.endOrigin(origin);
    }

    /// Writes the branch a decided `if` selects: its block, or the `if` an
    /// `else if` selects. An `if` without `else` has type `()` whichever
    /// branch is kept, so a selected block is bound to `_: ()`, and a false
    /// condition writes an empty block.
    fn renderDecision(self: *Renderer, plan: DecisionPlan, state: RenderState) RenderError!void {
        const origin = try self.beginOrigin(plan.conditional, state);
        const conditional = self.ast.conditional(plan.conditional);
        const selected = try self.evaluateCondition(conditional.cond, plan.condition, state);
        if (conditional.otherwise == ExprId.none) {
            if (selected) {
                const span = self.ast.exprSpan(conditional.then);
                try self.append("{\nlet _: () = ");
                try self.renderRange(span.start, span.end, state);
                try self.append("\n}");
            } else {
                try self.append("{}");
            }
        } else {
            const span = self.ast.exprSpan(if (selected) conditional.then else conditional.otherwise);
            try self.renderRange(span.start, span.end, state);
        }
        try self.endOrigin(origin);
    }

    fn evaluateCondition(self: *Renderer, expression: ExprId, condition: Condition, state: RenderState) RenderError!bool {
        const metadata = self.plan.metadata[condition.metadata_start..condition.metadata_end];
        const predicate = condition.predicate orelse return try self.evaluate(expression, metadata, state, .{}) != 0;
        const args = self.ast.call(predicate.call).args;
        var scratch = std.heap.stackFallback(512, self.gpa);
        const allocator = scratch.get();
        const params = self.ast.declParams(predicate.function);
        var names = try self.ast.parameterNames(allocator, params);
        defer names.deinit(allocator);
        const values = try allocator.alloc(u64, args.len);
        defer allocator.free(values);
        for (args, values) |arg, *value| value.* = try self.evaluate(arg, metadata, state, .{});
        const inputs: Inputs = .{ .params = params, .names = names, .values = values };
        const answer = try self.evaluate(predicate.body(self.ast), &.{}, state, inputs);
        return (answer != 0) != predicate.inverted;
    }

    /// Evaluate a checked scalar expression, representing a Bool as 0 or 1.
    fn evaluate(self: *Renderer, id: ExprId, metadata: []const MetadataPlan, state: RenderState, inputs: Inputs) RenderError!u64 {
        switch (self.ast.exprTag(id)) {
            .grouped => return self.evaluate(self.ast.unaryOperand(id), metadata, state, inputs),
            .not => return @intFromBool(try self.evaluate(self.ast.unaryOperand(id), metadata, state, inputs) == 0),
            .logical_and, .logical_or => {
                const operands = self.ast.binary(id);
                const lhs = try self.evaluate(operands.lhs, metadata, state, inputs) != 0;
                if (self.ast.exprTag(id) == .logical_and and !lhs) return 0;
                if (self.ast.exprTag(id) == .logical_or and lhs) return 1;
                return self.evaluate(operands.rhs, metadata, state, inputs);
            },
            .eq, .ne, .lt, .le, .gt, .ge => |tag| {
                const operands = self.ast.binary(id);
                if (tag == .eq or tag == .ne) {
                    const first = self.ast.withoutGroups(operands.lhs);
                    const category = if (descriptorKind(first, metadata)) |kind| descriptorCategory(kind) else null;
                    if (self.ast.exprTag(first) == .str_literal or category == .name) {
                        var a: std.ArrayList(u8) = .empty;
                        defer a.deinit(self.gpa);
                        var b: std.ArrayList(u8) = .empty;
                        defer b.deinit(self.gpa);
                        const lhs = try self.nameOperand(operands.lhs, metadata, state, &a);
                        const rhs = try self.nameOperand(operands.rhs, metadata, state, &b);
                        return @intFromBool(std.mem.eql(u8, lhs, rhs) == (tag == .eq));
                    }
                }
                const lhs = try self.evaluate(operands.lhs, metadata, state, inputs);
                const rhs = try self.evaluate(operands.rhs, metadata, state, inputs);
                return @intFromBool(switch (tag) {
                    .eq => lhs == rhs,
                    .ne => lhs != rhs,
                    .lt => lhs < rhs,
                    .le => lhs <= rhs,
                    .gt => lhs > rhs,
                    .ge => lhs >= rhs,
                    else => unreachable,
                });
            },
            .bool_literal => return @intFromBool(std.mem.eql(u8, self.ast.tokenText(self.ast.exprMain(id)), "true")),
            .int_literal => return integerLiteral(self.ast, id) orelse unreachable,
            .name_ref => return inputs.values[inputs.index(self.ast, id) orelse unreachable],
            .field, .call => {
                for (metadata) |plan| {
                    if (plan.expression != id) continue;
                    return switch (plan.kind) {
                        .component_finite, .component_is_constant, .component_ordered, .component_matches_literal, .component_has_default, .component_has_annotation, .component_annotation_count, .product_has_annotation, .product_has_field, .product_common_source, .product_annotation_count, .component_payloadless_enum, .component_boolean, .component_type_head, .component_argument_head, .component_optional => self.metadataNumber(plan, state),
                        .components_named => @intFromBool(self.componentsNamed()),
                        .case_has_annotation => @intFromBool(try self.caseHasAnnotation(plan, state)),
                        .case_ordinal => ordinalIndex(state.case orelse return error.UnsupportedReflectionTarget),
                        .component_count => try self.componentCount(state.case orelse return error.UnsupportedReflectionTarget),
                        .parameter_count => signatureParameters(self.ast, (try self.componentField(state)).signature, self.excluded_leading).len,
                        .component_ordinal => try state.ordinal(),
                        .parameter_value, .invoke, .projected, .parameter_name, .parameter_convention, .component_implementation, .case_name, .case_lower_name, .case_documentation, .component_name, .component_kebab_name, .component_camel_name, .component_documentation, .case_interpolate, .component_default, .component_annotation, .component_annotation_name, .component_requirement, .require_text, .component_unique, .component_include, .product_exclude_bounds, .product_annotation, .product_documentation => unreachable,
                    };
                }
                unreachable;
            },
            else => unreachable,
        }
    }

    fn renderOrdinal(self: *Renderer, plan: OrdinalPlan) RenderError!void {
        const outer_origin = try self.beginOrigin(plan.call, .{});
        try self.append("match read ");
        const operand = self.ast.exprSpan(plan.operand);
        try self.renderRange(operand.start, operand.end, .{});
        try self.append(" {\n");
        const case_count = try self.caseCount();
        for (0..case_count) |case_index| {
            const case: CaseOrdinal = @enumFromInt(case_index);
            const arm_origin = try self.beginOrigin(plan.call, .{ .case = case });
            try self.renderPattern(plan.call, BindingId.none, case, false);
            try self.append(" => UInt64(");
            try self.appendOrdinal(case_index);
            try self.append("),\n");
            try self.endOrigin(arm_origin);
        }
        try self.append("}");
        try self.endOrigin(outer_origin);
    }

    /// Renders the callee of `reflect.wrap(value)` as the placeholder `.wrap`,
    /// leaving the argument list as written, and records where its name is.
    fn renderWrap(self: *Renderer, plan: WrapPlan) RenderError!void {
        if (self.ast.declTag(self.target) != .enum_) return error.UnsupportedReflectionTarget;
        const origin = try self.beginOrigin(plan.call, .{});
        try self.append(".");
        const offset = std.math.cast(u32, self.out.items.len) orelse return error.GeneratedSourceTooLarge;
        try self.wraps.append(self.gpa, .{ .offset = offset, .parameter = plan.parameter });
        try self.append(wrap_placeholder);
        try self.endOrigin(origin);
    }

    fn renderFreeReference(self: *Renderer, reference: FreeReference) RenderError!void {
        try self.append(switch (reference.route) {
            .through_trait => self.qualifier orelse return,
            .through => |alias| alias,
            .as_written => return,
        });
        try self.append(".");
        try self.append(self.ast.tokenText(reference.member));
    }

    /// The leading underscores that make `original` a name no identifier of
    /// the member, target or derive spells, or zero for a name that already
    /// begins with one.
    fn unusedPrefix(self: *Renderer, original: []const u8) RenderError!u32 {
        if (std.mem.startsWith(u8, original, "_")) return 0;
        var candidate: std.ArrayList(u8) = .empty;
        defer candidate.deinit(self.gpa);
        try candidate.appendSlice(self.gpa, original);
        var prefix: u32 = 0;
        while (true) {
            if (candidate.items.len == std.math.maxInt(u32)) return error.GeneratedSourceTooLarge;
            try candidate.insert(self.gpa, 0, '_');
            prefix += 1;
            if (!self.taken(candidate.items)) return prefix;
        }
    }

    /// Marks unused what expansion left without a use: a parameter whose body
    /// references were all erased, and a copy of a local whose every use was
    /// in an unselected branch. Each is spelled with leading underscores.
    /// Contract roots follow a parameter's fresh spelling without counting as
    /// body uses. Generated member origins retain the public template names.
    fn markErasedUnused(self: *Renderer) RenderError!void {
        const Insertion = struct { offset: u32, prefix: u32 };
        var insertions: std.ArrayList(Insertion) = .empty;
        defer insertions.deinit(self.gpa);

        const parameter_prefixes = try self.gpa.alloc(u32, self.plan.parameters.len);
        defer self.gpa.free(parameter_prefixes);
        for (self.plan.parameters, 0..) |parameter, i| {
            parameter_prefixes[i] = if (self.parameter_used[i] or parameter.declaration == .none)
                0
            else
                try self.unusedPrefix(self.ast.tokenText(parameter.declaration));
        }
        for (self.parameter_positions.items) |position| {
            const prefix = parameter_prefixes[position.parameter];
            if (prefix != 0) try insertions.append(self.gpa, .{ .offset = position.offset, .prefix = prefix });
        }
        for (self.local_copies.items) |copy| {
            if (copy.used) continue;
            const prefix = try self.unusedPrefix(self.ast.tokenText(self.plan.erasable_locals[copy.local].declaration));
            if (prefix != 0) try insertions.append(self.gpa, .{ .offset = copy.offset, .prefix = prefix });
        }
        if (insertions.items.len == 0) return;
        std.mem.sortUnstable(Insertion, insertions.items, {}, struct {
            fn before(_: void, lhs: Insertion, rhs: Insertion) bool {
                return lhs.offset < rhs.offset;
            }
        }.before);

        // `inserted[i]` is how many bytes the first `i` insertions add.
        const inserted = try self.gpa.alloc(u32, insertions.items.len + 1);
        defer self.gpa.free(inserted);
        inserted[0] = 0;
        for (insertions.items, 0..) |insertion, i| inserted[i + 1] = try std.math.add(u32, inserted[i], insertion.prefix);
        const growth = inserted[insertions.items.len];
        if (growth > std.math.maxInt(u32) - self.out.items.len) return error.GeneratedSourceTooLarge;

        var renamed: std.ArrayList(u8) = .empty;
        errdefer renamed.deinit(self.gpa);
        try renamed.ensureTotalCapacity(self.gpa, self.out.items.len + growth);
        var copied: usize = 0;
        for (insertions.items) |insertion| {
            renamed.appendSliceAssumeCapacity(self.out.items[copied..insertion.offset]);
            for (0..insertion.prefix) |_| renamed.appendAssumeCapacity('_');
            copied = insertion.offset;
        }
        renamed.appendSliceAssumeCapacity(self.out.items[copied..]);
        self.out.deinit(self.gpa);
        self.out = renamed;

        // An origin moves by what was inserted before it: an underscore
        // written where the origin starts belongs to it, one where it ends
        // does not.
        const shift = struct {
            fn bytesBefore(all: []const Insertion, sums: []const u32, offset: u32) u32 {
                var lo: usize = 0;
                var hi = all.len;
                while (lo < hi) {
                    const mid = lo + (hi - lo) / 2;
                    if (all[mid].offset < offset) lo = mid + 1 else hi = mid;
                }
                return sums[lo];
            }
        }.bytesBefore;
        for (self.origins.items) |*origin| {
            origin.start += shift(insertions.items, inserted, origin.start);
            origin.end += shift(insertions.items, inserted, origin.end);
        }
    }
};

/// No copy of an erasable local is in scope.
const no_copy = std.math.maxInt(u32);

/// The identifiers a derive's target spells, which no name a rendering
/// makes may be. Read once per derive rather than once per member rendered,
/// since a derive of k entries on a target of k variants spells O(k) of them.
pub const Spelled = std.StringHashMapUnmanaged(void);

/// The identifiers `target` spells, its attributes included, since the
/// clause of a derive item writes names too. The caller owns the set.
pub fn spelledBy(gpa: std.mem.Allocator, ast: *const Ast, target: DeclId) std.mem.Allocator.Error!Spelled {
    var spelled: Spelled = .empty;
    errdefer spelled.deinit(gpa);
    var ranges: [2]token.TokenRange = undefined;
    var count: usize = 0;
    const groups = ast.declAttributeGroups(target);
    if (groups.len != 0) {
        ranges[count] = .{ .start = groups[0].tokens.start, .end = groups[groups.len - 1].tokens.end };
        count += 1;
    }
    ranges[count] = ast.declTokens(target);
    count += 1;
    for (ranges[0..count]) |tokens| {
        for (tokens.start.index()..tokens.end.index()) |i| {
            const at = token.TokenId.at(@intCast(i));
            if (ast.tokenTag(at) == .identifier) try spelled.put(gpa, ast.tokenText(at), {});
        }
    }
    return spelled;
}

pub fn renderMember(
    gpa: std.mem.Allocator,
    ast: *const Ast,
    derive: DeclId,
    target: DeclId,
    spelled: *const Spelled,
    plan: *const ReflectionMemberPlan,
    free_references: []const FreeReference,
    qualifier: ?[]const u8,
    template_arguments: []const []const u8,
    component_types: ComponentTypes,
    annotation_ids: *const AnnotationIds,
    consumer: ?*SiteConsumer,
    schemas: *schema.Index,
    schema_key: schema.Key,
    names: constfold.Names,
    folded: *constfold.Memo,
    metadata_expressions: []const CopiedMetadataExpression,
    component_shapes: []const FieldInfo,
    rejection: *?Rejection,
    checked_option_qualifier: ?[]const u8,
    excluded_leading: ?node.Convention,
) RenderError!RenderedMember {
    const existing_reflection_operations = try std.math.add(
        usize,
        try std.math.add(usize, plan.cases.len, plan.same_cases.len),
        try std.math.add(
            usize,
            try std.math.add(usize, plan.loops.len, plan.places.len),
            try std.math.add(
                usize,
                try std.math.add(usize, plan.metadata.len, plan.ordinals.len),
                try std.math.add(
                    usize,
                    try std.math.add(usize, plan.texts.len, plan.decisions.len),
                    try std.math.add(usize, plan.erasable_locals.len, plan.erasable_uses.len),
                ),
            ),
        ),
    );
    const construction_operations = try std.math.add(
        usize,
        try std.math.add(usize, try std.math.add(usize, plan.constructions.len, plan.wraps.len), plan.value_folds.len),
        try std.math.add(usize, try std.math.add(usize, plan.component_types.len, plan.locals.len), @intFromBool(plan.type_fold != null)),
    );
    const reflection_operations = try std.math.add(usize, existing_reflection_operations, construction_operations);
    var parameter_operations = try std.math.add(usize, try std.math.add(usize, plan.parameters.len, plan.type_parameters.len), plan.member_type_parameters.len);
    for (plan.parameters) |parameter| {
        parameter_operations = try std.math.add(usize, parameter_operations, parameter.references.len);
    }
    const operation_count = try std.math.add(
        usize,
        try std.math.add(
            usize,
            reflection_operations,
            rewritten: {
                var n: usize = 0;
                for (free_references) |reference| {
                    if (reference.rewritten(qualifier)) n += 1;
                }
                break :rewritten n;
            },
        ),
        parameter_operations,
    );
    const operations = try gpa.alloc(Operation, operation_count);
    defer gpa.free(operations);
    var at: usize = 0;
    for (plan.cases, 0..) |case, i| {
        operations[at] = .{ .span = ast.exprSpan(case.match), .kind = .case, .index = @intCast(i) };
        at += 1;
    }
    for (plan.same_cases, 0..) |same_case, i| {
        operations[at] = .{ .span = ast.exprSpan(same_case.match), .kind = .same_case, .index = @intCast(i) };
        at += 1;
    }
    for (plan.loops, 0..) |loop, i| {
        operations[at] = .{ .span = ast.exprSpan(loop.loop), .kind = .loop, .index = @intCast(i) };
        at += 1;
    }
    for (plan.places, 0..) |place, i| {
        operations[at] = .{ .span = ast.exprSpan(place.call), .kind = .place, .index = @intCast(i) };
        at += 1;
    }
    for (plan.metadata, 0..) |metadata, i| {
        operations[at] = .{ .span = ast.exprSpan(metadata.expression), .kind = .metadata, .index = @intCast(i) };
        at += 1;
    }
    for (plan.texts, 0..) |text, i| {
        operations[at] = .{ .span = ast.exprSpan(text.literal), .kind = .text, .index = @intCast(i) };
        at += 1;
    }
    for (plan.decisions, 0..) |decision, i| {
        operations[at] = .{ .span = ast.exprSpan(decision.conditional), .kind = .decision, .index = @intCast(i) };
        at += 1;
    }
    for (plan.erasable_locals, 0..) |local, i| {
        operations[at] = .{ .span = ast.tokenSpan(local.declaration), .kind = .erasable_declaration, .index = @intCast(i) };
        at += 1;
    }
    for (plan.erasable_uses, 0..) |use, i| {
        operations[at] = .{ .span = ast.tokenSpan(use.at), .kind = .erasable_use, .index = @intCast(i) };
        at += 1;
    }
    for (plan.ordinals, 0..) |ordinal, i| {
        operations[at] = .{ .span = ast.exprSpan(ordinal.call), .kind = .ordinal, .index = @intCast(i) };
        at += 1;
    }
    for (free_references, 0..) |reference, i| {
        if (!reference.rewritten(qualifier)) continue;
        operations[at] = .{ .span = ast.tokenSpan(reference.at), .kind = .free_reference, .index = @intCast(i) };
        at += 1;
    }
    for (plan.parameters, 0..) |parameter, i| {
        operations[at] = .{ .span = ast.tokenSpan(parameter.declaration), .kind = .parameter_declaration, .index = @intCast(i) };
        at += 1;
        for (parameter.references) |reference| {
            operations[at] = .{ .span = ast.tokenSpan(reference.at), .kind = if (reference.contract) .parameter_contract_reference else .parameter_reference, .index = @intCast(i) };
            at += 1;
        }
    }
    for (plan.type_parameters, 0..) |reference, i| {
        operations[at] = .{ .span = ast.tokenSpan(reference.at), .kind = .type_parameter, .index = @intCast(i) };
        at += 1;
    }
    for (plan.member_type_parameters, 0..) |reference, i| {
        operations[at] = .{ .span = ast.tokenSpan(reference.at), .kind = .member_type_parameter, .index = @intCast(i) };
        at += 1;
    }
    for (plan.wraps, 0..) |wrap, i| {
        operations[at] = .{ .span = ast.exprSpan(wrap.callee), .kind = .wrap, .index = @intCast(i) };
        at += 1;
    }
    for (plan.constructions, 0..) |construction, i| {
        operations[at] = .{ .span = ast.exprSpan(construction.call), .kind = .construction, .index = @intCast(i) };
        at += 1;
    }
    for (plan.component_types, 0..) |component_type, i| {
        operations[at] = .{ .span = ast.rangeSpan(component_type.tokens), .kind = .component_type, .index = @intCast(i) };
        at += 1;
    }
    if (plan.type_fold) |fold| {
        operations[at] = .{ .span = ast.rangeSpan(fold.tokens), .kind = .type_fold, .index = 0 };
        at += 1;
    }
    for (plan.value_folds, 0..) |fold, i| {
        operations[at] = .{ .span = ast.exprSpan(fold.call), .kind = .value_fold, .index = @intCast(i) };
        at += 1;
    }
    for (plan.locals, 0..) |local, i| {
        operations[at] = .{ .span = ast.tokenSpan(local.at), .kind = .local, .index = @intCast(i) };
        at += 1;
    }
    std.debug.assert(at == operations.len);
    std.mem.sortUnstable(Operation, operations, {}, Operation.before);

    const source = ast.partOf(ast.declTokens(plan.member).start).source;
    const parameter_used = try gpa.alloc(bool, plan.parameters.len);
    defer gpa.free(parameter_used);
    @memset(parameter_used, false);
    const current_copy = try gpa.alloc(u32, plan.erasable_locals.len);
    defer gpa.free(current_copy);
    @memset(current_copy, no_copy);
    const member_type_names = try gpa.alloc([]const u8, ast.declTypeParams(plan.member).len);
    @memset(member_type_names, "");
    var renderer: Renderer = .{
        .gpa = gpa,
        .ast = ast,
        .plan = plan,
        .free_references = free_references,
        .qualifier = qualifier,
        .template_arguments = template_arguments,
        .source = source,
        .target = target,
        .spelled = spelled,
        .component_types = component_types,
        .annotation_ids = annotation_ids,
        .consumer = consumer,
        .schemas = schemas,
        .schema_key = schema_key,
        .names = names,
        .folded = folded,
        .metadata_expressions = metadata_expressions,
        .component_shapes = component_shapes,
        .rejection = rejection,
        .checked_option_qualifier = checked_option_qualifier,
        .excluded_leading = excluded_leading,
        .operations = operations,
        .parameter_used = parameter_used,
        .member_type_names = member_type_names,
        .current_copy = current_copy,
    };
    defer renderer.deinit();
    try renderer.buildBindings(derive);
    const member = ast.declSpan(plan.member);
    try renderer.renderRange(member.start, member.end, .{});
    try renderer.markErasedUnused();
    const text = try renderer.out.toOwnedSlice(gpa);
    errdefer gpa.free(text);
    const origins = try renderer.origins.toOwnedSlice(gpa);
    errdefer gpa.free(origins);
    const wraps = try renderer.wraps.toOwnedSlice(gpa);
    return .{ .text = text, .origins = origins, .wraps = wraps };
}

test "unique spans compare names within separated text and reserve the final suffix" {
    const gpa = std.testing.allocator;
    for ([_][]const u8{ "literal", "a.<one>.<two>", "<one>.<two!>", "a.<one>." }) |text| {
        try std.testing.expect(try Renderer.uniqueSpans(gpa, text, "<", ">", ".", "!", null));
    }
    for ([_][]const u8{ "<a>.<a>", "<a>.<a!>", "<a!>.b", "a.<!>", "<>", "<x", "x>", "pre<x>", "<x>post", "<<x>>" }) |text| {
        try std.testing.expect(!try Renderer.uniqueSpans(gpa, text, "<", ">", ".", "!", null));
    }
}
