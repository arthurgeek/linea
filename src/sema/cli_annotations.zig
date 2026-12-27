//! Validate the part of a declarative CLI schema that is available as
//! literal metadata. Typed values and the generated schema calls remain
//! ordinary source checked by the normal typing and ownership passes.
const std = @import("std");
const ast_mod = @import("../syntax/ast.zig");
const node = @import("../syntax/node.zig");
const token = @import("../lexer/token.zig");
const Sink = @import("../diagnostics/sink.zig").Sink;
const Label = @import("../diagnostics/diagnostic.zig").Label;
const FieldShape = @import("reflection.zig").FieldShape;
const name_case = @import("../support/name_case.zig");
const Ast = ast_mod.Ast;
const ExprId = node.ExprId;
const DeclId = node.DeclId;
const TokenId = token.TokenId;

const Kind = enum { option, positional };
const FieldOptions = struct {
    kind: ?Kind = null,
    subcommand: bool = false,
    flatten: bool = false,
    other_metadata: bool = false,
    long: ExprId = .none,
    short: ExprId = .none,
    aliases: ExprId = .none,
    consistent_aliases: ExprId = .none,
    global: ExprId = .none,
    choice: bool = false,
    position: ExprId = .none,
    minimum: ExprId = .none,
    maximum: ExprId = .none,
    conflicts: ExprId = .none,
    requires: ExprId = .none,
    together: ExprId = .none,
    min_inclusive: bool = true,
    max_inclusive: bool = true,
};

const Origin = struct {
    token: TokenId,
    group: TokenId,
    flattened: bool,

    fn crosses(self: Origin, other: Origin) bool {
        return self.group != other.group and (self.flattened or other.flattened);
    }
};

const Validator = struct {
    ast: *const Ast,
    sink: *Sink,
    scratch: std.mem.Allocator,
    switches: std.StringHashMapUnmanaged(Origin) = .empty,
    positionals: std.StringHashMapUnmanaged(Origin) = .empty,
    identities: std.StringHashMapUnmanaged(Origin) = .empty,
    aggregate: bool = false,
    group: TokenId = .none,
    flattened: bool = false,
    optional_origin: ?Origin = null,
    subcommand_origin: ?Origin = null,
    valid: bool = true,
    optional_positionals: bool = false,
    fields: std.StringHashMapUnmanaged(void) = .empty,

    fn at(self: *Validator, where: TokenId, message: []const u8, label: []const u8) !void {
        if (self.aggregate) return;
        self.valid = false;
        try self.sink.addError(.t_derive, self.ast.fileOf(where), self.ast.tokenSpan(where), message, label);
    }

    fn atValue(self: *Validator, value: ExprId, message: []const u8, label: []const u8) !void {
        if (self.aggregate) return;
        self.valid = false;
        try self.sink.addError(.t_derive, self.ast.fileOfExpr(value), self.ast.exprSpan(value), message, label);
    }

    fn text(self: *Validator, value: ExprId) !?[]const u8 {
        if (value == .none or self.ast.exprTag(value) != .str_literal) {
            if (value != .none) try self.atValue(value, "write the CLI spelling as literal text", "schema identities must be known during derivation");
            return null;
        }
        var decoded: std.ArrayList(u8) = .empty;
        if (!try self.ast.literalText(self.scratch, &decoded, value)) {
            if (!self.aggregate) self.valid = false;
            return null;
        }
        return decoded.items;
    }

    fn validateProduct(self: *Validator, target: DeclId) !void {
        const range = self.ast.declAnnotationRange(target);
        var about_seen = false;
        var name_seen = false;
        var version_seen = false;
        for (self.ast.annotations[range.start..range.end]) |annotation| {
            if (annotation.namespace == .none or !std.mem.eql(u8, self.ast.tokenText(annotation.namespace), "cli")) continue;
            const member = if (annotation.name == .none) "" else self.ast.tokenText(annotation.name);
            const command = std.mem.eql(u8, member, "command");
            if (!command and !std.mem.eql(u8, member, "about") and !std.mem.eql(u8, member, "version")) {
                try self.at(annotation.name, "unknown CLI record annotation", "declare a command name, about or version text");
                continue;
            }
            const arguments = self.ast.annotation_arguments[annotation.arguments.start..annotation.arguments.end];
            if (arguments.len == 0) {
                try self.at(annotation.namespace, "CLI record metadata needs a value", "supply a name, about or version text");
            }
            for (arguments) |argument| {
                if (argument.value == .none) continue;
                const key = if (argument.name != .none) self.ast.tokenText(argument.name) else member;
                const seen: *bool = if (std.mem.eql(u8, key, "about") and (command or std.mem.eql(u8, member, "about")))
                    &about_seen
                else if (std.mem.eql(u8, key, "name") and command)
                    &name_seen
                else if (std.mem.eql(u8, key, "version") and (command or std.mem.eql(u8, member, "version")))
                    &version_seen
                else {
                    try self.atValue(argument.value, "unknown CLI record metadata", "choose name, about or version");
                    continue;
                };
                if (seen.*) try self.atValue(argument.value, "CLI record metadata is already declared", "choose one value for each key");
                seen.* = true;
                if (try self.text(argument.value)) |value| {
                    if (seen == &name_seen and (value.len == 0 or std.mem.indexOfScalar(u8, value, 0) != null))
                        try self.atValue(argument.value, "CLI command name must be nonempty text", "choose a valid executable spelling");
                    if (seen == &version_seen and (value.len == 0 or std.mem.indexOfAny(u8, value, "\x00\r\n") != null))
                        try self.atValue(argument.value, "CLI version must be nonempty single-line text", "choose a version string");
                }
            }
        }
    }

    fn selectKind(self: *Validator, options: *FieldOptions, kind: Kind, at_token: TokenId) !void {
        if (options.kind) |previous| {
            if (previous != kind) try self.at(at_token, "a CLI field cannot be both an option and a positional", "conflicting argument declaration");
        } else options.kind = kind;
    }

    fn setValue(self: *Validator, slot: *ExprId, argument: node.AnnotationArgument) !void {
        if (slot.* != .none) {
            try self.atValue(argument.value, "this CLI metadata value is already declared", "repeated schema metadata");
        } else slot.* = argument.value;
    }

    fn readField(self: *Validator, field: node.Field, shape: FieldShape) !?FieldOptions {
        var options: FieldOptions = .{};
        var seen = false;
        for (self.ast.annotations[field.annotations.start..field.annotations.end]) |annotation| {
            if (annotation.namespace == .none or !std.mem.eql(u8, self.ast.tokenText(annotation.namespace), "cli")) continue;
            seen = true;
            const member = if (annotation.name == .none) "" else self.ast.tokenText(annotation.name);
            if (std.mem.eql(u8, member, "flatten")) {
                if (options.flatten) try self.at(annotation.name, "a CLI field already declares flattening", "write the flatten annotation once");
                options.flatten = true;
                if (annotation.arguments.len() != 0) try self.at(annotation.name, "a flatten annotation has no values", "declare an argument record as the field type");
                continue;
            }
            if (std.mem.eql(u8, member, "subcommand")) {
                options.subcommand = true;
                if (annotation.arguments.len() != 0) try self.at(annotation.name, "a subcommand annotation has no values", "declare the command enum or Option of it as the field type");
                continue;
            }
            options.other_metadata = true;
            if (std.mem.eql(u8, member, "choice")) options.choice = true;
            if (std.mem.eql(u8, member, "option")) try self.selectKind(&options, .option, annotation.namespace) else if (std.mem.eql(u8, member, "positional")) try self.selectKind(&options, .positional, annotation.namespace) else if (member.len != 0 and !std.mem.eql(u8, member, "about") and !std.mem.eql(u8, member, "choice"))
                try self.at(annotation.name, "unknown CLI field annotation", "use option, positional, subcommand, flatten, about or choice");
            for (self.ast.annotation_arguments[annotation.arguments.start..annotation.arguments.end]) |argument| {
                if (argument.value == .none) {
                    if (!self.aggregate) self.valid = false;
                    continue;
                }
                const key = if (argument.name != .none) self.ast.tokenText(argument.name) else member;
                if (std.mem.eql(u8, key, "option") or std.mem.eql(u8, key, "long")) {
                    try self.selectKind(&options, .option, annotation.namespace);
                    try self.setValue(&options.long, argument);
                } else if (std.mem.eql(u8, key, "short")) {
                    try self.selectKind(&options, .option, annotation.namespace);
                    try self.setValue(&options.short, argument);
                } else if (std.mem.eql(u8, key, "aliases")) {
                    try self.selectKind(&options, .option, annotation.namespace);
                    try self.setValue(&options.aliases, argument);
                } else if (std.mem.eql(u8, key, "consistent_aliases")) {
                    try self.selectKind(&options, .option, annotation.namespace);
                    try self.setValue(&options.consistent_aliases, argument);
                    if (self.ast.exprTag(argument.value) != .bool_literal or !std.mem.eql(u8, self.ast.tokenText(self.ast.exprMain(argument.value)), "true"))
                        try self.atValue(argument.value, "CLI consistent aliases require true", "write true or omit this annotation");
                } else if (std.mem.eql(u8, key, "positional")) {
                    try self.selectKind(&options, .positional, annotation.namespace);
                    try self.setValue(&options.position, argument);
                } else if (std.mem.eql(u8, key, "min") or std.mem.eql(u8, key, "min_exclusive")) {
                    try self.setValue(&options.minimum, argument);
                    options.min_inclusive = std.mem.eql(u8, key, "min");
                } else if (std.mem.eql(u8, key, "max") or std.mem.eql(u8, key, "max_exclusive")) {
                    try self.setValue(&options.maximum, argument);
                    options.max_inclusive = std.mem.eql(u8, key, "max");
                } else if (std.mem.eql(u8, key, "conflicts")) {
                    try self.setValue(&options.conflicts, argument);
                } else if (std.mem.eql(u8, key, "requires")) {
                    try self.setValue(&options.requires, argument);
                } else if (std.mem.eql(u8, key, "together_with")) {
                    try self.setValue(&options.together, argument);
                } else if (std.mem.eql(u8, key, "about")) {
                    _ = try self.text(argument.value);
                } else if (std.mem.eql(u8, key, "choice")) {
                    options.choice = true;
                    if (self.ast.exprTag(argument.value) != .bool_literal or !std.mem.eql(u8, self.ast.tokenText(self.ast.exprMain(argument.value)), "true"))
                        try self.atValue(argument.value, "CLI choice metadata enables choice validation", "write true or omit this annotation");
                } else if (std.mem.eql(u8, key, "global")) {
                    try self.setValue(&options.global, argument);
                    if (self.ast.exprTag(argument.value) != .bool_literal)
                        try self.atValue(argument.value, "write this CLI switch as a literal Bool", "schema policy must be known during derivation");
                } else {
                    try self.atValue(argument.value, "unknown CLI field metadata", "this annotation key has no schema meaning");
                }
            }
        }
        return if (seen or field.default_value != .none or optionalShape(shape)) options else null;
    }

    // Only compare literals whose ordering agrees at both supported float
    // precisions. Ordinary typed defaults and runtime validation establish
    // the remaining cases, including nominal/refined constructors.
    fn literalNumber(self: *Validator, value: ExprId) ?f64 {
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

    fn literalOrder(self: *Validator, a: ExprId, b: ExprId) ?std.math.Order {
        const left = self.literalNumber(a) orelse return null;
        const right = self.literalNumber(b) orelse return null;
        if (!std.math.isFinite(left) or !std.math.isFinite(right)) return null;
        const wide = std.math.order(left, right);
        const narrow = std.math.order(@as(f32, @floatCast(left)), @as(f32, @floatCast(right)));
        return if (wide == narrow) wide else null;
    }

    fn identicalLiteral(self: *Validator, a: ExprId, b: ExprId) bool {
        if (a == .none or b == .none) return false;
        const tag = self.ast.exprTag(a);
        if (tag != self.ast.exprTag(b)) return false;
        return switch (tag) {
            .grouped, .negate => self.identicalLiteral(self.ast.unaryOperand(a), self.ast.unaryOperand(b)),
            .int_literal, .float_literal => std.mem.eql(u8, self.ast.tokenText(self.ast.exprMain(a)), self.ast.tokenText(self.ast.exprMain(b))),
            else => false,
        };
    }

    fn validateRange(self: *Validator, field: node.Field, options: FieldOptions) !void {
        for ([_]ExprId{ options.minimum, options.maximum }) |bound| {
            if (bound != .none and self.literalNumber(bound) != null and !std.math.isFinite(self.literalNumber(bound).?)) {
                try self.atValue(bound, "CLI range bound must be finite", "nonfinite range boundary");
            }
        }
        if (self.literalOrder(options.minimum, options.maximum)) |order| {
            if (order == .gt or (order == .eq and !(options.min_inclusive and options.max_inclusive))) {
                // Exact equality is only proven for small integral values
                // or identical textual literals; rounded wide integer text
                // must still reach its typed range check.
                if (order == .gt or self.identicalLiteral(options.minimum, options.maximum)) {
                    try self.atValue(options.maximum, "CLI range is empty or inverted", "choose compatible lower and upper bounds");
                }
            }
        }
        if (self.literalOrder(field.default_value, options.minimum)) |order| {
            if (order == .lt or (order == .eq and !options.min_inclusive and self.identicalLiteral(field.default_value, options.minimum))) try self.atValue(field.default_value, "CLI default is outside its minimum", "choose a default in the declared range");
        }
        if (self.literalOrder(field.default_value, options.maximum)) |order| {
            if (order == .gt or (order == .eq and !options.max_inclusive and self.identicalLiteral(field.default_value, options.maximum))) try self.atValue(field.default_value, "CLI default is outside its maximum", "choose a default in the declared range");
        }
    }

    fn validateRelationships(self: *Validator, field: node.Field, options: FieldOptions) !void {
        var targets: [3]?[]const u8 = @splat(null);
        for ([_]ExprId{ options.conflicts, options.requires, options.together }, 0..) |value, index| {
            if (value == .none) continue;
            const member = if (self.ast.exprTag(value) == .name_ref)
                self.ast.tokenText(self.ast.exprMain(value))
            else
                (try self.text(value)) orelse continue;
            if (!self.fields.contains(member) or std.mem.eql(u8, member, self.ast.tokenText(field.name))) {
                try self.atValue(value, "CLI relationship must name a different declared field", "unknown or self-dependent argument");
            } else targets[index] = member;
            if (options.position != .none and self.ast.exprTag(options.position) == .array_literal)
                try self.atValue(value, "a grouped positional cannot declare another relationship", "the two fields already form one all-or-nothing group");
        }
        if (targets[0]) |conflict| {
            for ([_]ExprId{ options.requires, options.together }, targets[1..]) |value, target| {
                if (target) |member| {
                    if (std.mem.eql(u8, conflict, member))
                        try self.atValue(value, "contradictory CLI field relationships", "a conflicting argument cannot also be required by this field");
                }
            }
        }
    }

    fn oneScalar(bytes: []const u8) bool {
        if (!std.unicode.utf8ValidateSlice(bytes) or bytes.len == 0) return false;
        // After validation, the first byte's UTF-8 width exactly identifies
        // how many bytes the first scalar occupies.
        const width: usize = if (bytes[0] < 0x80) 1 else if (bytes[0] < 0xe0) 2 else if (bytes[0] < 0xf0) 3 else 4;
        return bytes.len == width;
    }

    fn origin(self: *const Validator, at_token: TokenId) Origin {
        return .{ .token = at_token, .group = if (self.aggregate) self.group else at_token, .flattened = self.flattened };
    }

    // A reused declaration may supply the very same leaf token twice.
    // In that case the enclosing flatten field sites distinguish its uses.
    fn collision(self: *Validator, previous: Origin, current: Origin, message: []const u8) !void {
        if (!previous.crosses(current)) return;
        const same_leaf = previous.token == current.token;
        const first = if (same_leaf) previous.group else previous.token;
        const second = if (same_leaf) current.group else current.token;
        const labels = try self.sink.arena.alloc(Label, 2);
        labels[0] = .{
            .file = self.ast.fileOf(first),
            .span = self.ast.tokenSpan(first),
            .message = "the enclosing schema already declares this argument here",
            .style = .secondary,
        };
        labels[1] = .{
            .file = self.ast.fileOf(second),
            .span = self.ast.tokenSpan(second),
            .message = "this flattened schema conflicts with the earlier declaration",
            .style = .primary,
        };
        try self.sink.add(.{ .severity = .err, .code = .t_derive, .message = message, .labels = labels });
        self.valid = false;
    }

    fn namedCollision(self: *Validator, previous: Origin, current: Origin, kind: []const u8, spelling: []const u8) !void {
        if (!previous.crosses(current)) return;
        const message = try std.fmt.allocPrint(self.sink.arena, "flattened CLI {s} '{s}' is already declared", .{ kind, spelling });
        try self.collision(previous, current, message);
    }

    fn leafIdentity(self: *Validator, spelling: []const u8, at_token: TokenId) !void {
        const current = self.origin(at_token);
        const entry = try self.identities.getOrPut(self.scratch, spelling);
        if (entry.found_existing)
            try self.namedCollision(entry.value_ptr.*, current, "field identity", spelling)
        else
            entry.value_ptr.* = current;
    }

    fn collectLeaf(self: *Validator, field: node.Field, options: FieldOptions, shape: FieldShape) !void {
        if (options.subcommand) {
            const current = self.origin(field.name);
            if (self.subcommand_origin) |previous| {
                try self.collision(previous, current, "flattened CLI schema declares more than one subcommand group");
            } else self.subcommand_origin = current;
            return;
        }
        switch (options.kind orelse .option) {
            .option => {
                try self.leafIdentity(self.ast.tokenText(field.name), field.name);
                try self.option(field, options);
            },
            .positional => {
                // Named positionals additionally retain their structural
                // identity for relationships. Pair leaves instead use their
                // two declared positional names, never the wrapper field.
                if (options.position != .none and self.ast.exprTag(options.position) != .array_literal) {
                    if (try self.text(options.position)) |name| {
                        const identity = self.ast.tokenText(field.name);
                        if (!std.mem.eql(u8, identity, name)) try self.leafIdentity(identity, field.name);
                    }
                }
                try self.positional(field, options, shape);
            },
        }
    }

    fn noteOptional(self: *Validator, at_token: TokenId) void {
        self.optional_positionals = true;
        if (self.optional_origin == null) self.optional_origin = self.origin(at_token);
    }

    fn switchSpelling(self: *Validator, spelling: []const u8, at_token: TokenId, short: bool) !void {
        const valid = if (short)
            spelling.len > 1 and spelling[0] == '-' and !std.mem.startsWith(u8, spelling, "--") and
                oneScalar(spelling[1..])
        else
            spelling.len > 2 and std.mem.startsWith(u8, spelling, "--") and std.mem.indexOfScalar(u8, spelling, '=') == null;
        if (!valid or std.mem.indexOfScalar(u8, spelling, 0) != null) {
            try self.at(at_token, "invalid CLI switch spelling", if (short) "write one character after a dash" else "write a nonempty long name after two dashes, without '='");
            return;
        }
        if (std.mem.eql(u8, spelling, "--help") or std.mem.eql(u8, spelling, "-h") or
            std.mem.eql(u8, spelling, "--complete") or std.mem.eql(u8, spelling, "--generate-completions"))
        {
            try self.at(at_token, "CLI switch spelling is reserved", "this spelling belongs to generated help or completion");
            return;
        }
        const entry = try self.switches.getOrPut(self.scratch, spelling);
        const current = self.origin(at_token);
        if (entry.found_existing) {
            if (self.aggregate) {
                try self.namedCollision(entry.value_ptr.*, current, "switch", spelling);
            } else {
                try self.sink.addErrorFmt(.t_derive, self.ast.fileOf(at_token), self.ast.tokenSpan(at_token), "choose a unique CLI switch spelling", "switch '{s}' is already declared", .{spelling});
                self.valid = false;
            }
        } else entry.value_ptr.* = current;
    }

    fn option(self: *Validator, field: node.Field, options: FieldOptions) !void {
        if (options.long != .none) {
            if (try self.text(options.long)) |name|
                try self.switchSpelling(name, self.ast.exprMain(options.long), false);
        } else {
            const name = try std.fmt.allocPrint(self.scratch, "--{s}", .{self.ast.tokenText(field.name)});
            for (name[2..]) |*byte| byte.* = name_case.kebabByte(byte.*);
            try self.switchSpelling(name, field.name, false);
        }
        if (options.short != .none) {
            if (try self.text(options.short)) |name|
                try self.switchSpelling(name, self.ast.exprMain(options.short), true);
        }
        if (options.consistent_aliases != .none and options.aliases == .none)
            try self.atValue(options.consistent_aliases, "CLI consistent aliases require fixed value aliases", "declare aliases for this choice option");
        if (options.aliases == .none) return;
        if (self.ast.exprTag(options.aliases) != .array_literal) {
            try self.atValue(options.aliases, "write fixed aliases as a list of pairs", "each alias supplies its spelling and typed value");
            return;
        }
        for (self.ast.call(options.aliases).args) |alias| {
            if (self.ast.exprTag(alias) != .tuple_literal or self.ast.call(alias).args.len != 2) {
                try self.atValue(alias, "write an alias as (spelling, value)", "a fixed alias has two components");
                continue;
            }
            const spelling = self.ast.call(alias).args[0];
            if (try self.text(spelling)) |name|
                try self.switchSpelling(name, self.ast.exprMain(spelling), false);
        }
    }

    fn positionalSpelling(self: *Validator, spelling: []const u8, at_token: TokenId) !void {
        if (spelling.len == 0 or std.mem.indexOfScalar(u8, spelling, 0) != null) {
            try self.at(at_token, "invalid CLI positional name", "a positional name is nonempty text");
            return;
        }
        const entry = try self.positionals.getOrPut(self.scratch, spelling);
        const current = self.origin(at_token);
        if (entry.found_existing) {
            if (self.aggregate) {
                try self.namedCollision(entry.value_ptr.*, current, "positional", spelling);
            } else {
                try self.sink.addErrorFmt(.t_derive, self.ast.fileOf(at_token), self.ast.tokenSpan(at_token), "choose a unique CLI positional name", "positional '{s}' is already declared", .{spelling});
                self.valid = false;
            }
        } else {
            entry.value_ptr.* = current;
            if (self.aggregate) try self.leafIdentity(spelling, at_token);
        }
    }

    fn optionalShape(shape: FieldShape) bool {
        return shape == .optional or shape == .optional_text or shape == .optional_choice or shape == .optional_native_path;
    }

    fn noneDefault(self: *Validator, value: ExprId) bool {
        return self.ast.exprTag(value) == .variant_ref and std.mem.eql(u8, self.ast.tokenText(self.ast.exprMain(value)), "None");
    }

    fn positional(self: *Validator, field: node.Field, options: FieldOptions, shape: FieldShape) !void {
        if (self.optional_positionals and !optionalShape(shape) and shape != .unknown) {
            if (self.aggregate) {
                try self.collision(self.optional_origin.?, self.origin(field.name), "required CLI positional follows an optional positional in a flattened schema");
            } else {
                try self.at(field.name, "required CLI positional follows an optional positional", "put required arguments before optional arguments");
            }
        }
        if (optionalShape(shape)) self.noteOptional(field.name);
        if (options.aliases != .none or options.long != .none or options.short != .none or options.global != .none) {
            try self.at(field.name, "a positional cannot have switch spellings", "remove the option metadata");
        }
        if (field.default_value != .none and !(optionalShape(shape) and self.noneDefault(field.default_value))) {
            try self.atValue(field.default_value, "a positional cannot have a field default", "use Option for an optional positional");
        }
        if (options.position == .none) {
            try self.positionalSpelling(self.ast.tokenText(field.name), field.name);
            return;
        }
        if (self.ast.exprTag(options.position) != .array_literal) {
            if (try self.text(options.position)) |name| try self.positionalSpelling(name, self.ast.exprMain(options.position));
            return;
        }
        const positions = self.ast.call(options.position).args;
        if (positions.len != 2) {
            try self.atValue(options.position, "write a positional name as text or an all-or-nothing two-name list", "this positional group has unsupported cardinality");
            return;
        }
        for (positions) |position| {
            if (try self.text(position)) |name| try self.positionalSpelling(name, self.ast.exprMain(position));
        }
        // A two-name annotation is specifically the optional positional-pair
        // contract. The ordinary trait constraint checks Option[(T, U)].
        // All subsequent scalar cardinality is checked by the typed schema,
        // where the actual nominal Option identity is known.
        if (positions.len == 2) {
            if (options.minimum != .none or options.maximum != .none or options.choice)
                try self.atValue(options.position, "paired positional metadata cannot constrain one component", "put value constraints in the two component types");
            if (!optionalShape(shape) and shape != .unknown)
                try self.at(field.name, "a two-name positional group requires Option[(T, U)]", "the pair must be supplied together or omitted");
            self.noteOptional(field.name);
        }
    }
};

/// The caller has resolved the Arguments trait's identity and selected its
/// structural product template. Existing wrapper fields without metadata
/// keep their original schema behavior and cannot be inspected as literals.
pub fn validate(gpa: std.mem.Allocator, ast: *const Ast, sink: *Sink, target: DeclId, shapes: []const FieldShape) std.mem.Allocator.Error!bool {
    if (ast.declTag(target) != .struct_) return true;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var validator: Validator = .{ .ast = ast, .sink = sink, .scratch = arena.allocator() };
    try validator.validateProduct(target);
    for (ast.declFields(target)) |field| {
        if (field.name != .none) try validator.fields.put(validator.scratch, ast.tokenText(field.name), {});
    }
    var subcommand_seen = false;
    for (ast.declFields(target), shapes) |field, shape| {
        const options = try validator.readField(field, shape) orelse continue;
        if (field.name == .none) continue;
        if (options.flatten) {
            if (options.subcommand or options.other_metadata)
                try validator.at(field.name, "a flattened CLI field cannot combine other field metadata", "declare metadata on the argument record's own fields");
            if (field.default_value != .none)
                try validator.atValue(field.default_value, "a flattened CLI field has no default", "declare defaults on the flattened record's fields");
            if (Validator.optionalShape(shape))
                try validator.at(field.name, "a flattened CLI field is a required argument record", "put optionality on the record's leaf fields");
            continue;
        }
        if (options.subcommand) {
            if (subcommand_seen) try validator.at(field.name, "a CLI record declares more than one subcommand group", "choose one command field");
            subcommand_seen = true;
            if (options.other_metadata) try validator.at(field.name, "subcommands cannot combine option or positional metadata", "put options and positionals on the command case's argument record");
            if (field.default_value != .none and !(Validator.optionalShape(shape) and validator.noneDefault(field.default_value)))
                try validator.atValue(field.default_value, "a subcommand field has no typed default", "use Option to allow omission");
            continue;
        }
        if (options.consistent_aliases != .none and (options.minimum != .none or options.maximum != .none))
            try validator.atValue(options.consistent_aliases, "consistent choice aliases cannot combine a numerical range", "use fixed aliases or remove the range");
        try validator.validateRange(field, options);
        try validator.validateRelationships(field, options);
        if (Validator.optionalShape(shape) and field.default_value != .none and !validator.noneDefault(field.default_value))
            try validator.atValue(field.default_value, "an optional CLI field defaults to None", "use a required field with a typed default for another value");
        if (shape == .native_path or shape == .optional_native_path) {
            if (options.aliases != .none or options.minimum != .none or options.maximum != .none or options.choice)
                try validator.at(field.name, "native path arguments cannot have numeric bounds, fixed aliases or choices", "use a parsed value type for typed constraints");
            if (shape == .native_path and field.default_value != .none)
                try validator.atValue(field.default_value, "native path arguments have no owned default", "use an optional path and choose a default at the application boundary");
        }
        if (shape == .owned_text or shape == .optional_text) {
            if (options.aliases != .none or options.minimum != .none or options.maximum != .none or options.choice)
                try validator.at(field.name, "owned text arguments cannot have numeric bounds, fixed aliases or choices", "use a parsed value type for typed constraints");
            if (shape == .owned_text and field.default_value != .none)
                _ = try validator.text(field.default_value);
        }
        if (shape == .boolean and (options.kind orelse .option) == .option) {
            if (field.default_value != .none and (ast.exprTag(field.default_value) != .bool_literal or !std.mem.eql(u8, ast.tokenText(ast.exprMain(field.default_value)), "false")))
                try validator.atValue(field.default_value, "a CLI switch defaults to false", "use a valued option for other defaults");
            if (options.aliases != .none or options.minimum != .none or options.maximum != .none or options.choice)
                try validator.at(field.name, "a CLI switch cannot have value aliases, choices or bounds", "use a valued option for typed constraints");
        }
        switch (options.kind orelse .option) {
            .option => try validator.option(field, options),
            .positional => try validator.positional(field, options, shape),
        }
    }
    return validator.valid;
}

// Check only cross-origin collisions contributed by proven flattened
// products. Each direct group traverses each reachable declaration once;
// local collisions inside that group are checked at its own derive.
pub fn validateFlattened(gpa: std.mem.Allocator, ast: *const Ast, sink: *Sink, resolver: anytype, target: DeclId, trait: DeclId) std.mem.Allocator.Error!bool {
    const has_flatten = found: {
        for (ast.declFields(target)) |field| {
            for (ast.siteAnnotations(field.annotations)) |annotation| {
                if (annotation.namespace != .none and annotation.name != .none and
                    std.mem.eql(u8, ast.tokenText(annotation.namespace), "cli") and
                    std.mem.eql(u8, ast.tokenText(annotation.name), "flatten")) break :found true;
            }
        }
        break :found false;
    };
    if (!has_flatten) return true;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var validator: Validator = .{ .ast = ast, .sink = sink, .scratch = arena.allocator(), .aggregate = true };
    const Cursor = struct { target: DeclId, next: usize = 0 };
    var pending: std.ArrayList(Cursor) = .empty;
    var visited: std.AutoHashMapUnmanaged(DeclId, void) = .empty;
    for (ast.declFields(target)) |field| {
        if (field.name == .none) continue;
        const shape = resolver.reflectedFieldShape(field);
        const options = try validator.readField(field, shape) orelse continue;
        validator.group = field.name;
        validator.flattened = options.flatten;
        if (!options.flatten) {
            try validator.collectLeaf(field, options, shape);
            continue;
        }
        const nested = resolver.cliFlattenTarget(field, trait) orelse continue;
        pending.clearRetainingCapacity();
        visited.clearRetainingCapacity();
        try visited.put(validator.scratch, nested, {});
        try pending.append(validator.scratch, .{ .target = nested });
        while (pending.items.len != 0) {
            const cursor = &pending.items[pending.items.len - 1];
            const fields = ast.declFields(cursor.target);
            if (cursor.next == fields.len) {
                _ = pending.pop();
                continue;
            }
            const child = fields[cursor.next];
            cursor.next += 1;
            if (child.name == .none) continue;
            const child_shape = resolver.reflectedFieldShape(child);
            const child_options = try validator.readField(child, child_shape) orelse continue;
            if (child_options.flatten) {
                const child_target = resolver.cliFlattenTarget(child, trait) orelse continue;
                const entry = try visited.getOrPut(validator.scratch, child_target);
                if (entry.found_existing) continue;
                try pending.append(validator.scratch, .{ .target = child_target });
            } else {
                try validator.collectLeaf(child, child_options, child_shape);
            }
        }
    }
    return validator.valid;
}
