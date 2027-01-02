const std = @import("std");
const cloneColumns = @import("../support/columns.zig").cloneExact;
const tracy = @import("../support/tracy.zig");
const name_case = @import("../support/name_case.zig");
const testing = std.testing;

const Span = @import("../support/span.zig").Span;
const source_mod = @import("../support/source.zig");
const Source = source_mod.Source;
const FileId = source_mod.FileId;
const Sink = @import("../diagnostics/sink.zig").Sink;
const Interner = @import("../support/interner.zig").Interner;
const StringId = @import("../support/interner.zig").StringId;
const Code = @import("../diagnostics/diagnostic.zig").Code;
const Label = @import("../diagnostics/diagnostic.zig").Label;
const Edit = @import("../diagnostics/diagnostic.zig").Edit;
const Fix = @import("../diagnostics/diagnostic.zig").Fix;
const text_mod = @import("../support/text.zig");
const lexer_mod = @import("../lexer/lexer.zig");
const tokenize = lexer_mod.tokenize;
const tokenizeInto = lexer_mod.tokenizeInto;
const token = @import("../lexer/token.zig");
const Tag = token.Tag;
const TokenId = token.TokenId;
const TokenRange = token.TokenRange;
const TokenList = token.TokenList;
const Cursor = @import("cursor.zig").Cursor;
const ast_mod = @import("../syntax/ast.zig");
const Ast = ast_mod.Ast;
const FilePart = ast_mod.FilePart;
const dumpAst = @import("../syntax/dump.zig").dumpAst;
const node = @import("../syntax/node.zig");
const format_spec = @import("../syntax/format_spec.zig");
const Expr = node.Expr;
const ExprId = node.ExprId;
const StmtId = node.StmtId;

/// The help for a parenthesised type or expression holding one component and
/// a trailing comma, and the one for a tuple holding too many of either.
const one_component_help = "`(x)` groups `x`; drop the comma, or add a second component";
const too_many_help = "give a struct names past eight parts";
const remove_written_unit = "remove `-> ()`";
const omitted_unit_label = "a function writing no result returns `()`";

const delimiter_unknown = std.math.maxInt(u32);
const delimiter_invalid = delimiter_unknown - 1;

/// Prefix counts make memoized expression ranges independent of nesting.
/// Files without a caret need no range index. Construction is linear in the
/// file's tokens; each subsequent range query is constant time.
fn caretCounts(gpa: std.mem.Allocator, tags: []const Tag) std.mem.Allocator.Error![]u32 {
    if (std.mem.indexOfScalar(Tag, tags, .caret) == null) return &.{};
    const counts = try gpa.alloc(u32, tags.len + 1);
    counts[0] = 0;
    for (tags, 0..) |tag, i| counts[i + 1] = counts[i] + @intFromBool(tag == .caret);
    return counts;
}

/// Parses a token stream into a syntax tree.
///
/// Cannot fail on malformed input: unparseable regions become `err` nodes and
/// the tree is always complete. The only errors are allocation failures.
/// Consumes `tokens`, including on allocation failure.
pub fn parse(
    gpa: std.mem.Allocator,
    source: *const Source,
    file: FileId,
    tokens: TokenList,
    sink: *Sink,
) std.mem.Allocator.Error!Ast {
    const zone = tracy.beginZone(@src(), "parse");
    defer zone.end();

    var builder = Ast.Builder.init(gpa);
    errdefer builder.deinit();

    {
        var owned_tokens = tokens;
        errdefer owned_tokens.deinit(gpa);
        const delimiter_ends = try gpa.alloc(u32, tokens.len);
        defer gpa.free(delimiter_ends);
        @memset(delimiter_ends, delimiter_unknown);
        const carets = try caretCounts(gpa, tokens.items(.tag));
        defer gpa.free(carets);

        var type_exprs: Parser.TypeExprs = .{};
        defer type_exprs.deinit(gpa);
        var p: Parser = .{
            .gpa = gpa,
            .cursor = Cursor.init(tokens.slice(), source.text, 0, @intCast(tokens.len)),
            .builder = &builder,
            .sink = sink,
            .file = file,
            .delimiter_base = 0,
            .delimiter_ends = delimiter_ends,
            .caret_counts = carets,
            .type_exprs = &type_exprs,
        };
        try p.parseProgram();
    }
    return builder.finishOne(source.path, source.text, file, tokens);
}

/// Builds one tree out of several modules, each of several files.
///
/// A compilation is one tree rather than one per module for the same reason a
/// module is one tree rather than one per file: ids that run across the whole
/// thing let every later pass stay a walk over a representation, and the
/// boundaries that matter are recorded as ranges rather than as separate
/// arenas a pass would have to be taught about.
///
/// Modules arrive one at a time because which module comes next is read from
/// the imports of the one just parsed.
/// One file of a module: its bytes, and the id the file table gave them.
///
/// One value rather than two lists that have to line up. A `FilePart` pairs
/// the two for every span the tree goes on to hold, so a caller that lined
/// them up wrongly would hand every later pass an offset into the wrong file
/// -- and the only thing that said they agreed was an assert on their length.
pub const ParsedFile = struct {
    file: FileId,
    source: Source,
};

pub const Modules = struct {
    gpa: std.mem.Allocator,
    sink: *Sink,
    interner: *Interner,
    builder: Ast.Builder,
    tokens: TokenList = .empty,
    parts: std.ArrayList(FilePart) = .empty,

    pub fn init(gpa: std.mem.Allocator, sink: *Sink, interner: *Interner) Modules {
        return .{
            .gpa = gpa,
            .sink = sink,
            .interner = interner,
            .builder = Ast.Builder.init(gpa),
        };
    }

    /// Starts with an immutable source tree whose IDs remain an exact prefix.
    pub fn initPrefix(
        gpa: std.mem.Allocator,
        sink: *Sink,
        interner: *Interner,
        source: *const Ast,
    ) std.mem.Allocator.Error!Modules {
        var out: Modules = .{
            .gpa = gpa,
            .sink = sink,
            .interner = interner,
            .builder = try Ast.Builder.initPrefix(gpa, source),
        };
        errdefer out.deinit();

        out.tokens = try cloneColumns(token.Token, gpa, source.tokens);
        try out.parts.appendSlice(gpa, source.parts);
        return out;
    }

    /// Appends a cached generated suffix after all destination source syntax.
    /// Both trees share their source prefix and the complete cached interner.
    /// Generated source bytes are borrowed and must outlive the resulting AST.
    pub fn appendGenerated(self: *Modules, source: *const Ast, expanded: *const Ast) std.mem.Allocator.Error!@import("../syntax/relocation.zig").Relocation {
        const relocation_mod = @import("../syntax/relocation.zig");
        var destination = self.view();
        const relocation: relocation_mod.Relocation = .{ .source = relocation_mod.Mark.of(source), .destination = relocation_mod.Mark.of(&destination) };
        inline for (@typeInfo(Ast).@"struct".fields) |field| {
            const start = @field(relocation.source, field.name);
            const column = @field(expanded, field.name);
            if (comptime std.mem.eql(u8, field.name, "tokens")) {
                for (start..column.len) |i| try self.tokens.append(self.gpa, column.get(i));
            } else if (comptime std.mem.eql(u8, field.name, "parts")) {
                for (column[start..]) |row| try self.parts.append(self.gpa, relocation.value(row));
            } else if (comptime std.mem.eql(u8, field.name, "exprs") or std.mem.eql(u8, field.name, "stmts") or std.mem.eql(u8, field.name, "decls")) {
                for (start..column.len) |i| try @field(self.builder, field.name).append(self.gpa, relocation.value(column.get(i)));
            } else if (comptime std.mem.eql(u8, field.name, "extra")) {
                try self.builder.extra.appendSlice(self.gpa, column[start..]);
            } else {
                for (column[start..]) |row| try @field(self.builder, field.name).append(self.gpa, relocation.value(row));
            }
        }
        for (relocation.source.exprs..expanded.exprs.len) |i| relocation.extra(expanded.exprs.get(i), expanded.extra, self.builder.extra.items);
        return relocation;
    }

    pub fn deinit(self: *Modules) void {
        self.builder.deinit();
        self.tokens.deinit(self.gpa);
        self.parts.deinit(self.gpa);
    }

    /// Parses one module's files, and returns the declarations they added.
    pub fn add(
        self: *Modules,
        files: []const ParsedFile,
    ) std.mem.Allocator.Error!node.DeclRange {
        std.debug.assert(files.len > 0);

        const zone = tracy.beginZone(@src(), "parse.add");
        defer zone.end();

        const first = self.builder.declMark();
        const from = self.parts.items.len;

        var at: u32 = if (from == 0) 0 else self.parts.items[from - 1].token_end;
        for (files) |*f| {
            try tokenizeInto(self.gpa, &f.source, f.file, self.sink, self.interner, &self.tokens);
            try self.parts.append(self.gpa, .{
                .file = f.file,
                .path = f.source.path,
                .source = f.source.text,
                .token_start = at,
                .token_end = @intCast(self.tokens.len),
                // Filled in by the parse below, which is what decides them.
                .decl_start = 0,
                .decl_end = 0,
                .stmt_start = 0,
                .stmt_end = 0,
                .expr_start = 0,
                .expr_end = 0,
            });
            // Each file's stream ends in its own `eof`, which is where its
            // parse stops; the next file's first token is the one after it.
            at = @intCast(self.tokens.len);
        }

        const z_parse = tracy.beginZone(@src(), "parse");
        defer z_parse.end();
        for (self.parts.items[from..], files) |*part, *f| {
            part.decl_start = self.builder.declMark();
            part.stmt_start = self.builder.stmtMark();
            part.expr_start = self.builder.exprMark();

            const delimiter_ends = try self.gpa.alloc(u32, part.token_end - part.token_start);
            defer self.gpa.free(delimiter_ends);
            @memset(delimiter_ends, delimiter_unknown);
            const carets = try caretCounts(self.gpa, self.tokens.items(.tag)[part.token_start..part.token_end]);
            defer self.gpa.free(carets);
            var type_exprs: Parser.TypeExprs = .{};
            defer type_exprs.deinit(self.gpa);
            var p: Parser = .{
                .gpa = self.gpa,
                .cursor = Cursor.init(self.tokens.slice(), f.source.text, part.token_start, part.token_end),
                .builder = &self.builder,
                .sink = self.sink,
                .file = part.file,
                .delimiter_base = part.token_start,
                .delimiter_ends = delimiter_ends,
                .caret_counts = carets,
                .type_exprs = &type_exprs,
            };
            try p.parseProgram();

            // What this file added, which is every node the builder took
            // while its tokens were being read.
            part.decl_end = self.builder.declMark();
            part.stmt_end = self.builder.stmtMark();
            part.expr_end = self.builder.exprMark();
        }

        return .{ .start = first, .end = self.builder.declMark() };
    }

    /// What has been parsed so far, read-only.
    ///
    /// Borrowed, and valid only until the next `add`: every field is a slice
    /// into storage that still grows. This exists so the loader can read the
    /// imports of the module it just parsed with the same accessors every
    /// later pass uses, rather than a second set that could disagree. Never
    /// deinit one.
    pub fn view(self: *Modules) Ast {
        return .{
            .parts = self.parts.items,
            .tokens = self.tokens.slice(),
            .exprs = self.builder.exprs.slice(),
            .stmts = self.builder.stmts.slice(),
            .blocks = self.builder.blocks.items,
            .block_stmts = self.builder.block_stmts.items,
            .decls = self.builder.decls.slice(),
            .decl_attribute_groups = self.builder.decl_attribute_groups.items,
            .params = self.builder.params.items,
            .captures = self.builder.captures.items,
            .type_params = self.builder.type_params.items,
            .bounds = self.builder.bounds.items,
            .where_predicates = self.builder.where_predicates.items,
            .preconditions = self.builder.preconditions.items,
            .contracts = self.builder.contracts.items,
            .contract_steps = self.builder.contract_steps.items,
            .derive_traits = self.builder.derive_traits.items,
            .attribute_items = self.builder.attribute_items.items,
            .attribute_groups = self.builder.attribute_groups.items,
            .annotations = self.builder.annotations.items,
            .annotation_arguments = self.builder.annotation_arguments.items,
            .template_requirements = self.builder.template_requirements.items,
            .type_refs = self.builder.type_refs.items,
            .callable_types = self.builder.callable_types.items,
            .lambda_headers = self.builder.lambda_headers.items,
            .variants = self.builder.variants.items,
            .fields = self.builder.fields.items,
            .extra = self.builder.extra.items,
            .call_names = self.builder.call_names.items,
            .interpolation_formats = self.builder.interpolation_formats.items,
            .struct_literal_heads = self.builder.struct_literal_heads.items,
            .bracket_types = self.builder.bracket_types.items,
        };
    }

    /// Hands the tree over. The builder is empty afterwards, so a `deinit`
    /// that still runs -- a `defer` set up before the tree was wanted -- frees
    /// nothing the tree now owns.
    pub fn finish(self: *Modules) std.mem.Allocator.Error!Ast {
        const zone = tracy.beginZone(@src(), "parse.finish");
        defer zone.end();

        const parts = try self.parts.toOwnedSlice(self.gpa);
        errdefer self.gpa.free(parts);

        const tokens = self.tokens;
        self.tokens = .empty;
        return self.builder.finish(parts, tokens);
    }
};

/// Binding power of a binary operator; zero means the token is not one.
fn precedence(tag: Tag) u8 {
    return switch (tag) {
        // `..` and `..=` bind loosest of all: an end is a whole computation,
        // so a range is never an operand of another operator without
        // parentheses.
        .dot_dot, .dot_dot_equal => 1,
        // `||` binds next loosest and `&&` after it, so `a < b && c < d`
        // groups the comparisons first and `a && b || c` is `(a && b) || c`.
        .pipe_pipe => 2,
        .ampersand_ampersand => 3,
        // Comparison binds looser than arithmetic, so `a + 1 < b` groups the
        // arithmetic first.
        .equal_equal, .bang_equal, .less, .less_equal, .greater, .greater_equal => 4,
        .pipe => 5,
        .caret => 6,
        .ampersand => 7,
        .less_less, .greater_greater => 8,
        .plus, .minus => 9,
        .star, .slash, .percent => 10,
        else => 0,
    };
}

/// Whether a token opens a range.
fn isRangeOp(tag: Tag) bool {
    return tag == .dot_dot or tag == .dot_dot_equal;
}

fn binaryTag(tag: Tag) Expr.Tag {
    return switch (tag) {
        .plus => .add,
        .minus => .sub,
        .star => .mul,
        .slash => .div,
        .percent => .rem,
        .ampersand => .bit_and,
        .pipe => .bit_or,
        .caret => .bit_xor,
        .less_less => .shift_left,
        .greater_greater => .shift_right,
        .ampersand_ampersand => .logical_and,
        .pipe_pipe => .logical_or,
        .equal_equal => .eq,
        .bang_equal => .ne,
        .less => .lt,
        .less_equal => .le,
        .greater => .gt,
        .greater_equal => .ge,
        else => unreachable,
    };
}

/// Whether a token is a comparison, which is what makes a chain of them a
/// syntax error rather than a comparison against a `Bool`.
fn isComparison(tag: Tag) bool {
    return switch (tag) {
        .equal_equal, .bang_equal, .less, .less_equal, .greater, .greater_equal => true,
        else => false,
    };
}

/// The deepest an expression, or a written type, may nest.
///
/// Chosen an order of magnitude below where any build mode runs out of stack,
/// so the limit is the same number everywhere rather than a property of how
/// the compiler was built. Nothing written by hand comes near it, and a
/// generator that does has found a bug in itself.
///
/// What is bounded is the height of the tree the parser hands on, not the
/// frames it spent building it: the two differ wherever a form is read in a
/// loop and built upwards. Bounding the tree bounds every later pass, each of
/// which walks the same shape and recurses the same way.
pub const max_nesting = node.max_tree_height;

const nesting_limit_label = std.fmt.comptimePrint("the limit is {d} levels", .{max_nesting});

const Parser = struct {
    gpa: std.mem.Allocator,
    cursor: Cursor,
    builder: *Ast.Builder,
    sink: *Sink,
    /// Which file this parse is of, so a diagnostic raised anywhere in the
    /// recursive descent names it without being handed it.
    file: FileId,
    /// Matching delimiter endpoints for this file, populated lazily. A scan
    /// records every nested pair it crosses, so lookahead over nested generic
    /// arguments visits each token once rather than once per possible head.
    delimiter_base: u32,
    delimiter_ends: []u32,
    caret_counts: []const u32,
    /// The expressions written inside types read so far in this file, which
    /// another reading of the same tokens may take as they are. Outside the
    /// parser's own value, which an attempt copies and restores, so the list
    /// is one list.
    type_exprs: *TypeExprs,
    /// The standalone derives this file wrote, whose helps are written once
    /// its declarations are read.
    refused_derives: std.ArrayList(RefusedDerive) = .empty,
    /// The entry point's declared return type, or `.none` for a bare program.
    /// How many levels are open above what is being read. Recursive descent
    /// uses one stack frame per level, and the stack is a resource the
    /// language does not describe, so the bound is stated here rather than
    /// discovered by exhausting it.
    depth: u32 = 0,
    /// Whether a default in a lambda's parameter list is being read, where a
    /// `|` closes the list rather than opening a lambda a jump carries.
    lambda_default_lists: ?u32 = null,
    /// The deepest `depth` reached inside the subtree being measured. A form
    /// read in a loop is built above operands already finished, so how tall
    /// its tree is cannot be read off the frames still open: this is what
    /// carries a finished operand's height back to the loop stacking levels
    /// on top of it.
    deepest: u32 = 0,
    written_type_depth: u32 = 0,
    /// Whether the written type about to be read is a declaration's result,
    /// whose selection a line break may split. Nothing in a declaration's
    /// position opens with `.`, so a line that does is read with the type and
    /// refused once, instead of leaving the declaration without a body and
    /// the next line as no declaration.
    result_may_split: bool = false,
    /// Whether the bound has already been reported. One nesting error is the
    /// whole of what a reader can act on; the rest would name the same place.
    reported_nesting: bool = false,
    /// How many index brackets are open around what is being read.
    ///
    /// `^k` is written where an index is and nowhere else, so the position is
    /// what admits it: outside a bracket the caret begins no expression and
    /// gets the answer every token that begins none gets. Counted rather than
    /// flagged, because a bracket may be written inside another one.
    indexes: u32 = 0,
    /// How many comma-separated lists of expressions the cursor is inside
    /// with no block between: a call's arguments, an array's elements, a
    /// tuple's components or a group, a structure literal's values, and a
    /// `match`'s arms. Inside one, a region that begins at a token the lexer
    /// refused ends at the next comma or closer at its own depth, so the
    /// elements after it are read.
    lists: u32 = 0,
    /// Whether this is the outer, undelimited expression in a control header.
    /// Its following brace opens the control body. `parseFull` clears this
    /// while it reads, and every delimited position reads through it, so a
    /// literal inside an argument, group, arm, interpolation, `copy(...)` or
    /// `panic(...)` keeps its ordinary meaning.
    control_header: bool = false,
    /// The refinement clause being read, while one is being read.
    ///
    /// A clause is written on the line its `where` opens and reads no
    /// further, so a token demanded past that line is not one the clause is
    /// missing: the line break ended the declaration. Held here rather than
    /// checked at each position of the clause, so every position -- the one
    /// inside a bound among them, and any a later clause form brings --
    /// answers for the break through the one rule.
    clause: ?Clause = null,
    /// A contract-list comma left for an enclosing parameter/type list or
    /// lambda body. Its token identity distinguishes it from later commas.
    pending_contract_comma: TokenId = .none,
    pending_contract_index: usize = 0,
    /// The statement being read, and the `{` of the block holding it; see
    /// `endStatement`, which measures a skipped tail against them.
    statement: StatementLine = .{},
    /// The last line end `lineEndAfter` found: no line break lies in
    /// `source[from..end]`, and `end` is a break or the end of the source.
    /// Kept for the whole parse, so the skips of many statements on one line
    /// scan that line once rather than once each.
    line_end: ?LineEnd = null,

    const LineEnd = struct { from: usize, end: usize };

    /// What an expression written inside a type was read under, as far as it
    /// decides how the expression reads. The nesting depth is left out: a
    /// reading is kept with how far it reaches below where it began, and is
    /// taken only where that reach stays inside the nesting limit.
    const TypeExprContext = struct {
        /// Whether a written type is open around the expression, which
        /// decides whether a type inside it counts towards its height.
        in_written_type: bool,
        in_lambda_default: bool,
        result_may_split: bool,
        reported_nesting: bool,
        control_header: bool,
        clause: ?Clause,
        pending_contract_comma: TokenId,
        pending_contract_index: usize,
        statement: StatementLine,
    };

    /// One expression written inside a type, an array's length or a callable
    /// type parameter's default, that read without a diagnostic and left the
    /// parser as it found it.
    ///
    /// A bracket after a path is read as type arguments and as an index, and
    /// a type inside it is reached by both readings and by the readings of
    /// every bracket around it. Each would read the expression again and keep
    /// its own copy, so nested brackets around it would read it once per
    /// combination of readings, twice as often for each bracket around it.
    /// The expression is one expression with one meaning in every one of
    /// them, so they hold the one copy and it is read once.
    const TypeExpr = struct {
        /// The token the expression begins at and the token after it.
        start: u32,
        end: u32,
        expr: ExprId,
        /// How many levels the expression stands above where it was read.
        height: u32,
        /// How many levels below where it was read the reading went, counting
        /// every level a nesting check was asked about, inside an attempt or
        /// not. A reading at another depth asks the same checks that many
        /// levels below it, and they answer alike while they stay inside the
        /// limit.
        reach: u32,
        context: TypeExprContext,
        /// Whether it was read inside an index bracket, where `^` begins an
        /// expression, and whether it holds a `^` for that to matter to.
        indexed: bool,
        caret: bool,
        /// The builder's rows once the expression was read. A rollback to
        /// fewer took some of the expression's rows with it.
        rows: Ast.Builder.Checkpoint,
    };

    const TypeExprs = struct {
        /// In the order they were read, so the ones a rollback takes are at
        /// the end.
        read: std.ArrayList(TypeExpr) = .empty,
        /// The newest expression beginning at each token.
        by_start: std.AutoHashMapUnmanaged(u32, u32) = .empty,
        /// The deepest level a nesting check has been asked about. Outside
        /// the parser's value, like the list, so an attempt that is undone
        /// still counts towards the reach of the reading around it.
        deepest_asked: u32 = 0,

        fn deinit(self: *TypeExprs, gpa: std.mem.Allocator) void {
            self.read.deinit(gpa);
            self.by_start.deinit(gpa);
        }

        fn at(self: *const TypeExprs, start: u32) ?TypeExpr {
            const index = self.by_start.get(start) orelse return null;
            return self.read.items[index];
        }

        fn keep(self: *TypeExprs, gpa: std.mem.Allocator, kept: TypeExpr) std.mem.Allocator.Error!void {
            try self.by_start.ensureUnusedCapacity(gpa, 1);
            try self.read.append(gpa, kept);
            self.by_start.putAssumeCapacity(kept.start, @intCast(self.read.items.len - 1));
        }

        /// Forgets every expression holding a row the builder no longer has.
        fn rollback(self: *TypeExprs, to: Ast.Builder.Checkpoint) void {
            while (self.read.items.len > 0) {
                const last = self.read.items[self.read.items.len - 1];
                const gone = for (last.rows.lengths, to.lengths) |held, kept| {
                    if (held > kept) break true;
                } else false;
                if (!gone) return;
                const index: u32 = @intCast(self.read.items.len - 1);
                if (self.by_start.get(last.start) == index) _ = self.by_start.remove(last.start);
                _ = self.read.pop();
            }
        }
    };

    fn atLambdaDefault(self: *const Parser) bool {
        return self.lambda_default_lists == self.lists;
    }

    fn typeExprContext(self: *const Parser) TypeExprContext {
        return .{
            .in_written_type = self.written_type_depth != 0,
            .in_lambda_default = self.atLambdaDefault(),
            .result_may_split = self.result_may_split,
            .reported_nesting = self.reported_nesting,
            .control_header = self.control_header,
            .clause = self.clause,
            .pending_contract_comma = self.pending_contract_comma,
            .pending_contract_index = self.pending_contract_index,
            .statement = self.statement,
        };
    }

    /// Whether one more level opened here would be past the nesting limit.
    /// Every nesting check asks through here, so the deepest level asked
    /// about is known to `parseTypeExpression`.
    fn atNestingLimit(self: *Parser) bool {
        self.type_exprs.deepest_asked = @max(self.type_exprs.deepest_asked, self.depth + 1);
        return self.depth == max_nesting;
    }

    /// An expression written inside a type, the cursor on its first token.
    /// Taken from the expressions already read where one began at this token
    /// under the same context and its reach from here stays inside the
    /// nesting limit, and read and kept otherwise.
    ///
    /// **Bound:** each such expression is read once wherever its reach from
    /// the depths it is reached at stays inside the limit, so the tokens a
    /// type reading or an index reading holds are read once per bracket
    /// around them that reads them, not once per combination of readings.
    fn parseTypeExpression(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.index;
        const context = self.typeExprContext();
        const indexed = self.indexes > 0;
        if (self.type_exprs.at(start)) |known| {
            if (std.meta.eql(known.context, context) and
                (known.indexed == indexed or !known.caret) and
                self.depth + known.reach <= max_nesting)
            {
                self.cursor.seek(known.end);
                self.deepest = @max(self.deepest, self.depth + known.height);
                self.type_exprs.deepest_asked = @max(self.type_exprs.deepest_asked, self.depth + known.reach);
                return known.expr;
            }
        }

        const said = self.sink.list.items.len;
        // Measured from this level, as an operand is, so the height can be
        // given to another place the same expression is read at.
        const outer = self.deepest;
        self.deepest = self.depth;
        const outer_asked = self.type_exprs.deepest_asked;
        self.type_exprs.deepest_asked = self.depth;
        const expr = try self.parseFull();
        const height = self.deepest - self.depth;
        const reach = self.type_exprs.deepest_asked - self.depth;
        self.deepest = @max(outer, self.deepest);
        self.type_exprs.deepest_asked = @max(outer_asked, self.type_exprs.deepest_asked);

        const end = self.cursor.index;
        if (end > start and
            self.sink.list.items.len == said and
            std.meta.eql(context, self.typeExprContext()) and
            self.depth + reach <= max_nesting)
        {
            const caret = self.caret_counts.len != 0 and
                self.caret_counts[end - self.delimiter_base] != self.caret_counts[start - self.delimiter_base];
            try self.type_exprs.keep(self.gpa, .{
                .start = start,
                .end = end,
                .expr = expr,
                .height = height,
                .reach = reach,
                .context = context,
                .indexed = indexed,
                .caret = caret,
                .rows = self.builder.checkpoint(),
            });
        }
        return expr;
    }

    /// Where a statement sits, for measuring the closers a skip meets.
    ///
    /// `indent` is the leading whitespace of the line the statement starts
    /// on when the statement begins that line. A statement written after
    /// something else on its line keeps the indentation of the statement
    /// before it in its block, or of the statement holding its block when it
    /// is the first. `begins_line` says the statement begins its line.
    const StatementLine = struct {
        start: TokenId = .none,
        indent: []const u8 = "",
        open: TokenId = .none,
        begins_line: bool = true,
    };

    fn delimiterEnd(self: *Parser, open: TokenId) ?TokenId {
        const slot = open.index() - self.delimiter_base;
        const known = self.delimiter_ends[slot];
        if (known != delimiter_unknown) return if (known == delimiter_invalid) null else TokenId.at(known);

        var openings: [max_nesting]u32 = undefined;
        var kinds: [max_nesting]Tag = undefined;
        var depth: usize = 0;
        var i = open.index();
        while (i < self.cursor.tags.len) : (i += 1) {
            const tag = self.cursor.tags[i];
            switch (tag) {
                .l_paren, .l_bracket, .l_brace => {
                    if (depth == max_nesting) break;
                    openings[depth] = @intCast(i);
                    kinds[depth] = tag;
                    depth += 1;
                },
                .r_paren, .r_bracket, .r_brace => {
                    if (depth == 0) break;
                    const want: Tag = switch (tag) {
                        .r_paren => .l_paren,
                        .r_bracket => .l_bracket,
                        .r_brace => .l_brace,
                        else => unreachable,
                    };
                    if (kinds[depth - 1] != want) break;
                    depth -= 1;
                    self.delimiter_ends[openings[depth] - self.delimiter_base] = @intCast(i);
                    if (depth == 0) return TokenId.at(i);
                },
                .eof => break,
                else => {},
            }
        }
        for (openings[0..depth]) |opening| self.delimiter_ends[opening - self.delimiter_base] = delimiter_invalid;
        return null;
    }

    fn startsNamedStructLiteral(self: *Parser) bool {
        if (self.control_header or !self.cursor.at(.identifier)) return false;
        var cursor = self.cursor;
        _ = cursor.advance();
        while (!cursor.precededByNewline() and cursor.eat(.dot) != null) {
            if (cursor.eat(.identifier) == null) return false;
        }
        if (!cursor.precededByNewline() and cursor.at(.l_bracket)) {
            const close = self.delimiterEnd(cursor.current()) orelse return false;
            cursor.seek(@intCast(close.index() + 1));
        }
        return !cursor.precededByNewline() and cursor.at(.l_brace);
    }

    /// A refinement clause's region, and what has been said about leaving it.
    const Clause = struct {
        /// The first token past the line the clause is written on.
        end: u32,
        /// Whether the break has been reported. The break is one mistake
        /// however many of the clause's positions then find nothing.
        reported: bool = false,
    };

    /// The height of the expression being read, which is not the number of
    /// frames open while reading it.
    ///
    /// A chain of operators, or of `.` suffixes, is read in a loop: each turn
    /// builds a node above operands already finished, so the tree grows a
    /// level while the frame count stands still. The limit is on the tree
    /// every later pass walks, so a loop that stacks a level counts it here,
    /// against the same number `depth` is checked against.
    const Measure = struct {
        parser: *Parser,
        /// The level this expression sits at, which its height is measured
        /// from.
        base: u32,
        /// The enclosing measurement, which this one's height folds back into.
        outer: u32,
        height: u32 = 0,

        fn begin(parser: *Parser) Measure {
            const m: Measure = .{
                .parser = parser,
                .base = parser.depth,
                .outer = parser.deepest,
            };
            parser.deepest = parser.depth;
            return m;
        }

        /// Takes in the operand just read, and readies the next one.
        fn operand(self: *Measure) void {
            self.height = @max(self.height, self.parser.deepest - self.base);
            self.parser.deepest = self.base;
        }

        /// One level built above everything read so far. False where that
        /// level would be past the limit.
        fn wrap(self: *Measure) bool {
            self.height += 1;
            const asked = &self.parser.type_exprs.deepest_asked;
            asked.* = @max(asked.*, self.base + self.height);
            return self.base + self.height <= max_nesting;
        }

        fn finish(self: *Measure) void {
            self.parser.deepest = @max(self.outer, self.base + self.height);
        }
    };

    fn rangeFrom(self: *const Parser, start: TokenId) TokenRange {
        return .{ .start = start, .end = self.cursor.current() };
    }

    /// A program is a list of declarations.
    ///
    /// Which of them is the entry point is a question about names, so it is
    /// the resolver's rather than the parser's: here a declaration is a
    /// declaration.
    fn parseProgram(self: *Parser) !void {
        const first_decl = self.builder.declMark();
        defer {
            self.refused_derives.deinit(self.gpa);
            self.refused_derives = .empty;
        }
        while (!self.cursor.atEnd()) {
            var attributes = try self.parseAttributes();
            while (self.atBareAttributeWord()) {
                try self.reportBareAttributeWord(false);
            }
            // The visibility prefix is read here rather than in each rule, so
            // a declaration form added later cannot forget to accept one.
            const at = if (attributes.first != .none) attributes.first else self.cursor.current();
            // These occupy one slot rather than modifying one another: each is
            // one answer to how far the declaration's name reaches.
            const visibility: node.Visibility = if (self.cursor.eat(.keyword_pub) != null)
                .pub_
            else if (self.cursor.eat(.keyword_internal) != null)
                .internal_
            else
                .private;

            // A modifier rather than a fourth visibility, for the reason
            // `linear` is a modifier: who may name a declaration and whether a
            // linker publishes it are two questions, and `pub export` says one
            // of each.
            const is_export = self.cursor.eat(.keyword_export) != null;

            // Attributes and the removed policy prefixes written after the
            // visibility are read so the declaration keeps both, and reported
            // with the order that is accepted.
            while (self.atBareAttributeWord()) {
                try self.reportBareAttributeWord(true);
            }
            if (self.cursor.at(.at_sign)) {
                try self.reportAt(.s_entry, self.cursor.current(), "attributes precede the visibility", "move the attribute before `pub`, `internal` or `export`");
                try self.continueAttributes(&attributes);
            }

            // Ownership policy is independent of declaration visibility.
            const policy = attributes.policy;

            // `test` is a modifier on a function rather than a declaration form
            // of its own. What it settles is who writes the call and whether
            // the declaration is emitted; everything else about it is a
            // function's, so it is read here with the other prefixes and
            // refused below wherever it would say nothing.
            const is_benchmark = self.atBenchmark();
            if (is_benchmark) _ = self.cursor.advance();
            const is_test = is_benchmark or self.cursor.eat(.keyword_test) != null;
            const expects_trap = !is_benchmark and is_test and self.cursor.eat(.keyword_trap) != null;
            const default_at = if (self.atDefaultImplementation()) self.cursor.advance() else TokenId.none;

            // `template Label …` with its `impl` left out or misspelt is still a
            // template: at the start of a declaration, `template` followed by
            // a name begins nothing else, so it is read as one and refused
            // once, rather than as a statement the recovery skips into.
            const is_template = self.atTemplateImplementation() or self.atTemplateMissingImpl();
            if (self.cursor.at(.keyword_impl) or is_template) {
                // An `impl` declares no name, so there is nothing for `pub` to
                // export and nothing for `linear` to describe: a modifier here
                // was read and dropped, which is the shape of a mistake that
                // never says anything. Each member carries its own visibility.
                if (is_test) {
                    // Its own rule and its own name: an `impl` declares no body
                    // to run, which is what [S-Test] says about every form the
                    // modifier does not reach.
                    try self.reportAt(
                        .s_test,
                        at,
                        "only a function is a test",
                        "an impl declares no body to run",
                    );
                }
                if (attributes.recognized) {
                    try self.reportAt(
                        .s_entry,
                        attributes.first,
                        "attributes attach only to a type declaration",
                        "an impl is behaviour, not a nominal type declaration",
                    );
                }
                if (visibility != .private or is_export) {
                    try self.reportAt(
                        .s_entry,
                        at,
                        "an impl takes no visibility, ownership or export modifier",
                        "a modifier belongs on the type, or on a member",
                    );
                }
                const d = try self.parseImpl(is_template, default_at);
                self.builder.markAttributeGroups(d, attributes.groups);
                continue;
            }

            if (self.cursor.at(.keyword_derive)) {
                if (attributes.recognized) {
                    try self.reportAt(.s_entry, attributes.first, "attributes attach only to a type declaration", "place them before a struct, enum, or newtype");
                }
                const d = try self.parseRefusedDerive(attributes.first != .none or is_test or visibility != .private or is_export);
                self.builder.markAttributeGroups(d, attributes.groups);
                continue;
            }

            // Whether what follows is the one form a test may be, read before
            // the dispatch consumes it.
            const at_test_name = is_test and self.atTestName();

            const declared: ?node.DeclId = if (at_test_name)
                try self.parseCase(is_benchmark)
            else if (self.cursor.at(.keyword_fn))
                try self.parseFunction(.top_level)
            else if (self.cursor.at(.keyword_extern))
                try self.parseExtern()
            else if (self.cursor.at(.keyword_trait))
                try self.parseTrait(attributes.derive_traits.len() != 0)
            else if (self.cursor.at(.keyword_import))
                try self.parseImport()
            else if (self.cursor.at(.keyword_use))
                try self.parseUse()
            else if (self.cursor.at(.keyword_enum))
                try self.parseEnum(attributes.derive_traits)
            else if (self.cursor.at(.keyword_struct))
                try self.parseStruct()
            else if (self.cursor.at(.keyword_let))
                try self.parseConstant()
            else if (self.atNewtype())
                try self.parseNewtype()
            else if (self.atAlias())
                try self.parseAlias()
            else
                null;

            if (declared) |d| {
                self.builder.markAttributeGroups(d, attributes.groups);
                self.builder.decls.items(.annotations)[d.index()] = attributes.annotations;
                const type_target = switch (self.builder.decls.items(.tag)[d.index()]) {
                    .struct_, .enum_, .newtype => true,
                    else => false,
                };
                if (attributes.annotation != .none and self.builder.decls.items(.tag)[d.index()] != .function) {
                    try self.reportAt(.s_entry, attributes.annotation, "an annotation schema declares a function signature", "place this attribute before a function");
                }
                const trait_derive = self.builder.decls.items(.tag)[d.index()] == .trait_ and attributes.derive_traits.len() != 0;
                if (trait_derive) {
                    for (self.builder.attribute_groups.items[attributes.groups.start..attributes.groups.end]) |group| {
                        for (self.builder.attribute_items.items[group.items.start..group.items.end]) |item| {
                            if (item.kind != .derive) try self.reportAt(.s_entry, item.name, "a trait accepts only structural derivation", "place representation and ownership attributes on a type");
                        }
                    }
                    self.builder.markAttachedDeriveTraits(d, attributes.derive_traits);
                }
                if (attributes.recognized and !type_target and !trait_derive) {
                    try self.reportAt(.s_entry, attributes.first, "attributes attach only to a type declaration", "place them before a struct, enum, or newtype");
                }
                if (attributes.carrier != .none and self.builder.decls.items(.tag)[d.index()] == .newtype) {
                    try self.reportAt(.s_entry, attributes.carrier, "a carrier is a struct or an enum", "a newtype names one existing type; mark a struct or an enum instead");
                }
                if (type_target and attributes.shareable != .none) try self.checkShareable(attributes, self.builder.decls.items(.tag)[d.index()] == .newtype);
                if (type_target and self.builder.decls.items(.tag)[d.index()] != .enum_) self.builder.markAttachedDeriveTraits(d, attributes.derive_traits);
                if (type_target and attributes.sealed) {
                    if (visibility != .private) {
                        try self.reportAt(.s_entry, attributes.first, "opaque does not combine with another visibility", "remove `pub` or `internal`");
                    }
                    self.builder.markVisibility(d, .opaque_, at);
                } else {
                    self.builder.markVisibility(d, visibility, at);
                }
                if (is_test and !at_test_name) {
                    try self.reportAt(
                        .s_test,
                        at,
                        "a test is named by a string",
                        "write the test's name as a string after `test`",
                    );
                } else if (is_test and visibility != .private) {
                    // Nothing in the language may name a test: the compiler
                    // writes the only call to one. So exporting it names an
                    // export no import can reach.
                    try self.reportAt(
                        .s_test,
                        at,
                        if (is_benchmark) "a benchmark declares no visibility" else "a test declares no visibility",
                        if (is_benchmark) "the compiler writes the only call to a benchmark, so nothing can import it" else "the compiler writes the only call to a test, so nothing can import it",
                    );
                }
                if (is_benchmark and is_export) try self.reportAt(.s_test, at, "a benchmark declares no export", "the compiler writes its only call");
                self.builder.markOwnershipPolicy(d, policy);
                // As written, not as accepted. A modifier the language
                // refuses is still a token the source holds, and the formatter
                // reprints what was written -- one recorded only where it is
                // legal is one the formatter deletes, which turns a refused
                // program into a different program.
                self.builder.markTest(d, is_test);
                if (is_benchmark) self.builder.markBenchmark(d);
                self.builder.markExpectedTrap(d, expects_trap);
                self.builder.markExport(d, is_export);
                continue;
            }

            if (attributes.recognized) {
                try self.reportAt(
                    .s_entry,
                    attributes.first,
                    "an attribute requires a nominal type declaration",
                    "write a struct, enum, or newtype after this attribute",
                );
            } else if (attributes.first != .none and self.cursor.atEnd()) {
                // The attribute already reported that it names nothing.
            } else if (is_test) {
                try self.reportAt(
                    .s_test,
                    at,
                    "a test is named by a string",
                    "write the test's name as a string after `test`",
                );
            } else {
                try self.reportAt(
                    .s_entry,
                    at,
                    "a program is a list of declarations",
                    "expected `fn` here",
                );
            }
            // Skip to the next declaration rather than the next token, so one
            // stray region does not report once per token it contains.
            while (!self.cursor.atEnd() and !self.atDeclaration()) {
                _ = self.cursor.advance();
            }
        }
        try self.reviseRefusedDerives(first_decl);
    }

    /// Whether the cursor sits on an attribute word written without its `@`.
    fn atBareAttributeWord(self: *const Parser) bool {
        return self.cursor.at(.keyword_opaque) or self.cursor.at(.keyword_linear) or
            self.cursor.at(.keyword_copyable) or self.cursor.at(.keyword_carrier) or self.cursor.at(.keyword_unshareable) or
            self.cursor.at(.keyword_shareable);
    }

    /// Reports a bare attribute word and steps over it. Every word
    /// `atDeclaration` accepts as a declaration start is consumed by
    /// `parseProgram`, so recovery always makes progress.
    fn reportBareAttributeWord(self: *Parser, after_visibility: bool) !void {
        const carrier = self.cursor.at(.keyword_carrier);
        const unshareable = self.cursor.at(.keyword_unshareable);
        const shareable = self.cursor.at(.keyword_shareable);
        const word = self.cursor.advance();
        if (carrier or unshareable or shareable) {
            const help = if (after_visibility) "write `@` before this word, ahead of the visibility" else "write `@` before this word";
            const message = if (carrier) "carrier is a declaration attribute" else if (unshareable) "unshareable is a declaration attribute" else "shareable is a declaration attribute";
            return self.reportAt(.s_entry, word, message, help);
        }
        const help = if (after_visibility) "write `@` before this policy, ahead of the visibility" else "write `@` before this policy";
        try self.reportAt(.s_entry, word, "type policies are declaration attributes", help);
    }

    const ParsedAttributes = struct {
        first: TokenId = .none,
        groups: node.AttributeGroupRange = node.AttributeGroupRange.empty,
        annotations: node.AnnotationRange = .empty,
        policy: node.OwnershipPolicy = .affine,
        sealed: bool = false,
        derive_traits: node.DeriveTraitRange = node.DeriveTraitRange.empty,
        /// Whether any item named a closed attribute. An attribute that named
        /// nothing is already reported, so its target is not judged again.
        recognized: bool = false,
        annotation: TokenId = .none,
        saw_linear: bool = false,
        saw_copyable: bool = false,
        /// The `carrier` item, where one was written.
        carrier: TokenId = .none,
        /// The `unshareable` item, where one was written.
        unshareable: TokenId = .none,
        /// The `shareable` item, where one was written.
        shareable: TokenId = .none,
    };

    fn parseAttributes(self: *Parser) !ParsedAttributes {
        var result: ParsedAttributes = .{};
        try self.continueAttributes(&result);
        return result;
    }

    /// Reads attribute groups into `result`, extending what earlier groups of
    /// the same declaration recorded. Groups written after the visibility are
    /// reported by the caller and still modify the declaration, so they are
    /// read by this same routine rather than merged field by field.
    fn continueAttributes(self: *Parser, result: *ParsedAttributes) !void {
        const group_start = if (result.first == .none) self.builder.attributeGroupMark() else result.groups.start;
        const annotation_start: u32 = if (result.annotations.len() == 0) @intCast(self.builder.annotations.items.len) else result.annotations.start;
        const exclusive_reported = result.saw_linear and result.saw_copyable;
        while (self.cursor.at(.at_sign)) {
            if (self.atSiteAnnotation()) {
                if (result.first == .none) result.first = self.cursor.current();
                try self.parseSiteAnnotation();
                result.recognized = true;
                continue;
            }
            const at = self.cursor.advance();
            if (result.first == .none) result.first = at;
            const item_start = self.builder.attributeItemMark();
            const open = self.cursor.eat(.l_paren) orelse TokenId.none;
            if (open != .none and self.cursor.at(.r_paren)) {
                try self.reportAt(.s_entry, open, "an attribute group is not empty", "name at least one closed attribute");
            }
            if (open == .none and (self.cursor.atEnd() or self.atDeclaration()) and !self.atAttributeItem() and !self.cursor.at(.keyword_derive)) {
                try self.reportAt(.s_entry, at, "expected an attribute name after `@`", "use `opaque`, `linear`, `copyable`, `carrier`, `unshareable`, `shareable`, or `derive(...)`");
                try self.builder.addAttributeItem(.{
                    .kind = .unknown,
                    .name = at,
                    .tokens = .{ .start = at, .end = self.cursor.current() },
                    .derive_traits = .empty,
                });
            }
            while (!self.cursor.atEnd() and (open == .none or !self.cursor.at(.r_paren))) {
                if (open == .none and self.builder.attributeItemMark() != item_start) break;
                if (open != .none and self.atDeclaration() and !self.atGroupedAttributeItem()) break;
                const item_at = self.cursor.current();
                var kind: node.AttributeItemKind = .unknown;
                var traits = node.DeriveTraitRange.empty;
                var annotation_target: ?node.AnnotationTarget = null;
                var annotation_derive: TokenId = .none;
                if (self.cursor.eat(.keyword_opaque) != null) {
                    kind = .opaque_;
                    if (result.sealed) try self.reportAt(.s_entry, item_at, "an attribute is written once", "remove the repeated `opaque`");
                    result.sealed = true;
                } else if (self.cursor.eat(.keyword_linear) != null) {
                    kind = .linear;
                    if (result.saw_linear) try self.reportAt(.s_entry, item_at, "an attribute is written once", "remove the repeated `linear`");
                    result.saw_linear = true;
                    result.policy = .linear;
                } else if (self.cursor.eat(.keyword_copyable) != null) {
                    kind = .copyable;
                    if (result.saw_copyable) try self.reportAt(.s_entry, item_at, "an attribute is written once", "remove the repeated `copyable`");
                    result.saw_copyable = true;
                    result.policy = .copyable;
                } else if (self.cursor.eat(.keyword_carrier) != null) {
                    kind = .carrier;
                    if (result.carrier != .none) try self.reportAt(.s_entry, item_at, "an attribute is written once", "remove the repeated `carrier`");
                    if (result.carrier == .none) result.carrier = item_at;
                } else if (self.cursor.eat(.keyword_unshareable) != null) {
                    kind = .unshareable;
                    if (result.unshareable != .none) try self.reportAt(.s_entry, item_at, "an attribute is written once", "remove the repeated `unshareable`");
                    if (result.unshareable == .none) result.unshareable = item_at;
                } else if (self.cursor.eat(.keyword_shareable) != null) {
                    kind = .shareable;
                    if (result.shareable != .none) try self.reportAt(.s_entry, item_at, "an attribute is written once", "remove the repeated `shareable`");
                    if (result.shareable == .none) result.shareable = item_at;
                } else if (self.cursor.at(.identifier) and std.mem.eql(u8, self.cursor.textOf(item_at), "annotation")) {
                    kind = .annotation;
                    if (result.annotation != .none) try self.reportAt(.s_entry, item_at, "an annotation schema has one target declaration", "remove the repeated attribute");
                    result.annotation = item_at;
                    _ = self.cursor.advance();
                    if (self.cursor.eat(.l_paren) != null) {
                        const target = self.cursor.current();
                        if (self.cursor.at(.identifier)) {
                            annotation_target = std.meta.stringToEnum(node.AnnotationTarget, self.cursor.textOf(target));
                            _ = self.cursor.advance();
                        }
                        if (self.cursor.eat(.comma) != null) {
                            if (self.cursor.eat(.keyword_derive) == null or self.cursor.eat(.colon) == null) {
                                try self.reportAt(.s_entry, self.cursor.current(), "expected a derive request", "write derive: followed by a trait");
                            }
                            annotation_derive = try self.expectName(.s_entry, "expected a trait name", "name the trait requested by the payload");
                        }
                        if ((annotation_target == .payload) != (annotation_derive != .none)) {
                            try self.reportAt(.s_entry, item_at, "a payload schema names a derive request", "write annotation(payload, derive: Trait)");
                        }
                        if (self.cursor.eat(.r_paren) == null) try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "close the annotation target");
                    }
                    if (annotation_target == null) try self.reportAt(.s_entry, item_at, "an annotation declares its permitted targets", "choose a field, product, sum, both or payload annotation schema");
                } else if (self.cursor.eat(.keyword_derive) != null) {
                    kind = .derive;
                    const binders_open = if (self.cursor.at(.l_bracket)) self.cursor.current() else TokenId.none;
                    const binders = try self.parseTypeParams(.refused);
                    if (!self.cursor.at(.l_paren)) {
                        try self.reportAt(.s_params, item_at, "derive attributes carry a parenthesized trait list", "write `derive(Trait)`");
                    } else {
                        const parsed = try self.parseDeriveTraits(true);
                        traits = parsed.range;
                        for (self.builder.derive_traits.items[traits.start..traits.end]) |*entry| {
                            entry.clause.binders = binders;
                            entry.clause.binders_open = binders_open;
                        }
                        if (traits.len() != 0) {
                            if (result.derive_traits.len() == 0) result.derive_traits.start = traits.start;
                            result.derive_traits.end = traits.end;
                        }
                        if (traits.len() == 0) try self.reportAt(.t_derive, item_at, "a derive request is not empty", "name at least one trait");
                    }
                } else {
                    try self.reportAt(.s_entry, item_at, "attribute names are closed", "use `opaque`, `linear`, `copyable`, `carrier`, `unshareable`, `shareable`, or `derive(...)`");
                    // The rest of this item is part of the refused name, up to
                    // the separator or the group's end.
                    if (!self.cursor.at(.comma) and !self.cursor.at(.r_paren) and !self.cursor.atEnd()) _ = self.cursor.advance();
                    if (open != .none) {
                        while (!self.cursor.atEnd() and !self.cursor.at(.comma) and !self.cursor.at(.r_paren) and !self.atDeclaration()) _ = self.cursor.advance();
                    }
                }
                if (kind != .unknown and kind != .annotation) result.recognized = true;
                try self.builder.addAttributeItem(.{
                    .kind = kind,
                    .annotation_target = annotation_target,
                    .annotation_derive = annotation_derive,
                    .name = item_at,
                    .tokens = .{ .start = item_at, .end = self.cursor.current() },
                    .derive_traits = traits,
                });
                if (open == .none) break;
                if (self.cursor.eat(.comma) == null) {
                    // Only another item makes a missing comma the problem;
                    // otherwise the group is what is left unclosed.
                    if (!self.atGroupedAttributeItem()) break;
                    try self.reportAt(.s_params, self.cursor.current(), "expected `,` between attributes", "separate grouped attributes with commas");
                }
            }
            var close = TokenId.none;
            if (open != .none) close = self.cursor.eat(.r_paren) orelse missing: {
                try self.reportAt(.s_params, self.cursor.current(), "expected `)`", "an attribute group closes before its declaration");
                break :missing TokenId.none;
            };
            try self.builder.addAttributeGroup(.{
                .at = at,
                .open = open,
                .close = close,
                .items = .{ .start = item_start, .end = self.builder.attributeItemMark() },
                .tokens = .{ .start = at, .end = self.cursor.current() },
            });
        }
        if (result.saw_linear and result.saw_copyable and !exclusive_reported) {
            try self.reportAt(.s_entry, result.first, "linear and copyable are exclusive", "choose one ownership policy");
        }
        // Copies of a value reach what it reaches. A copyable type reaches
        // shared state through a borrow of an `unshareable` owner, which
        // makes it unshareable and is carried by every copy; declaring the
        // copyable type itself `unshareable` would let copies share state
        // that no borrow ties together.
        if (result.saw_copyable and result.unshareable != .none) {
            try self.reportAt(.s_entry, result.unshareable, "copyable and unshareable are exclusive", "drop `unshareable` and reach the shared state through a borrow of an `@unshareable` owner");
        }
        result.groups = .{ .start = group_start, .end = self.builder.attributeGroupMark() };
        result.annotations = if (annotation_start == self.builder.annotations.items.len) .empty else .{ .start = annotation_start, .end = @intCast(self.builder.annotations.items.len) };
    }

    // Site metadata is separate from closed built-in ownership and derive
    // attributes. Qualified spellings name the namespace and member.
    fn atSiteAnnotation(self: *const Parser) bool {
        return self.cursor.at(.at_sign) and self.cursor.peekAt(1) == .identifier and self.cursor.peekAt(2) == .dot;
    }

    fn parseSiteAnnotation(self: *Parser) std.mem.Allocator.Error!void {
        const at = self.cursor.advance();
        const namespace = self.cursor.advance();
        const name = if (self.cursor.eat(.dot) != null)
            try self.expectName(.s_entry, "expected an annotation name", "name the metadata member after the namespace")
        else
            TokenId.none;
        const first: u32 = @intCast(self.builder.annotation_arguments.items.len);
        if (self.cursor.eat(.l_paren) != null) {
            var naming = false;
            self.lists += 1;
            defer self.lists -= 1;
            while (!self.cursor.atEnd() and !self.cursor.at(.r_paren) and !self.atDeclaration()) {
                const before = self.cursor.current();
                var key: TokenId = .none;
                if (self.cursor.at(.identifier) and (self.cursor.peekAt(1) == .colon or self.cursor.peekAt(1) == .equal)) {
                    key = self.cursor.advance();
                    _ = self.cursor.advance();
                    naming = true;
                } else if (naming) {
                    try self.reportAt(.s_args, before, "a positional annotation argument follows a named one", "move it before the named arguments");
                }
                const value = try self.parseFull();
                try self.builder.annotation_arguments.append(self.gpa, .{ .name = key, .value = value });
                if (self.cursor.eat(.comma) == null) break;
                if (self.cursor.current() == before) _ = self.cursor.advance();
            }
            if (self.cursor.eat(.r_paren) == null) {
                try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "this annotation is never closed");
            }
        }
        const end: u32 = @intCast(self.builder.annotation_arguments.items.len);
        try self.builder.annotations.append(self.gpa, .{
            .namespace = namespace,
            .name = name,
            .arguments = if (first == end) .empty else .{ .start = first, .end = end },
            .tokens = self.rangeFrom(at),
        });
    }

    /// `shareable` vouches for the C object a sealed newtype names: a struct
    /// or an enum is `Shareable` where its parts are, and an unsealed newtype
    /// can be made from any number, so it names no object.
    fn checkShareable(self: *Parser, attributes: ParsedAttributes, newtype: bool) !void {
        const at = attributes.shareable;
        if (!newtype) return self.reportAt(.s_entry, at, "only a newtype names an object C holds, so `shareable` vouches for nothing here", "a struct or an enum is `Shareable` where its parts are; drop `shareable`");
        if (attributes.unshareable != .none) return self.reportAt(.s_entry, at, "shareable and unshareable are exclusive", "keep the one that says whether a read of this type writes");
        if (!attributes.sealed) return self.reportAt(.s_entry, at, "only a sealed newtype names an object C holds, so `shareable` vouches for nothing here", "write `opaque` beside it on the handle, or drop `shareable`");
    }

    fn atAttributeItem(self: *const Parser) bool {
        return self.cursor.at(.keyword_opaque) or
            self.cursor.at(.keyword_linear) or
            self.cursor.at(.keyword_copyable) or
            self.cursor.at(.keyword_carrier) or
            self.cursor.at(.keyword_unshareable) or
            self.cursor.at(.keyword_shareable) or
            (self.cursor.at(.keyword_derive) and (self.cursor.peekAt(1) == .l_paren or self.cursor.peekAt(1) == .l_bracket));
    }

    /// An item inside `@(...)`. A `derive` that the group's `,` or `)`
    /// follows is the attribute missing its trait list, not a standalone
    /// derive request.
    fn atGroupedAttributeItem(self: *const Parser) bool {
        if (self.atAttributeItem()) return true;
        if (!self.cursor.at(.keyword_derive)) return false;
        const next = self.cursor.peekAt(1);
        return next == .r_paren or next == .comma;
    }

    /// Whether a function is being written where a type's parts belong.
    ///
    /// A type declaration is its representation, which is exactly what
    /// `opaque` seals; what a type can do is written in an `impl`, which may
    /// sit in any file of the module. One question each.
    fn atMember(self: *const Parser) bool {
        return switch (self.cursor.peek()) {
            .keyword_fn, .keyword_pub, .keyword_internal, .keyword_impl, .keyword_trait, .keyword_extern => true,
            else => false,
        };
    }

    /// Reports and steps over what a type's braces hold before, or instead
    /// of, one of its parts, so the parts written after it are still read.
    ///
    /// An attribute and a visibility belong to the declaration, so each is
    /// reported and the part it precedes is read as written. A member belongs
    /// to an `impl`, so it is reported and skipped whole: through its body's
    /// braces where it has one, otherwise to the comma or brace that ends the
    /// position it took or to the end of its line. True where a member was
    /// skipped and no part follows in this position.
    fn stepOverTypeIntruders(self: *Parser, code: Code, holds: []const u8) std.mem.Allocator.Error!bool {
        while (true) {
            if (self.cursor.at(.at_sign)) {
                try self.reportAt(.s_entry, self.cursor.current(), "attributes precede the type declaration", "move this attribute above the declaration");
                _ = self.cursor.advance();
                if (self.cursor.at(.l_paren)) {
                    self.skipBalanced();
                } else if (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
                    _ = self.cursor.advance();
                    if (self.cursor.at(.l_paren)) self.skipBalanced();
                }
                continue;
            }
            if ((self.cursor.at(.keyword_pub) or self.cursor.at(.keyword_internal)) and self.cursor.peekAt(1) == .identifier) {
                try self.reportAt(code, self.cursor.current(), "a type's parts take the type's visibility", "remove this visibility");
                _ = self.cursor.advance();
                continue;
            }
            if (!self.atMember()) return false;

            const member = self.cursor.current();
            try self.reportAt(code, member, holds, "a function belongs to an `impl`");
            while (!self.cursor.atEnd() and !self.cursor.at(.comma) and !self.cursor.at(.r_brace)) {
                // A member without a body ends with its line, as a
                // declaration does.
                if (self.cursor.current() != member and self.cursor.precededByNewline()) break;
                if (self.cursor.at(.l_brace)) {
                    self.skipBalanced();
                    break;
                }
                if (self.cursor.at(.l_paren) or self.cursor.at(.l_bracket)) {
                    self.skipBalanced();
                    continue;
                }
                _ = self.cursor.advance();
            }
            _ = self.cursor.eat(.comma);
            return true;
        }
    }

    /// Steps over the delimited run the cursor is at, through its matching
    /// closer, or to the end where it is never closed.
    fn skipBalanced(self: *Parser) void {
        if (self.delimiterEnd(self.cursor.current())) |close| {
            self.cursor.seek(@intCast(close.index() + 1));
            return;
        }
        while (!self.cursor.atEnd()) _ = self.cursor.advance();
    }

    /// `impl Name { ... }`: the behaviour of a type, written outside it.
    ///
    /// The braces after `struct` or `enum` hold the representation and nothing
    /// else, which is what `opaque` seals -- putting members there too would
    /// invite the reading that it seals them as well, and it does not: a
    /// member carries its own visibility.
    ///
    /// A type may have any number of these, in any file of its module, so a
    /// type's behaviour is split across files exactly as a module is.
    fn parseImpl(self: *Parser, is_template: bool, default_at: TokenId) std.mem.Allocator.Error!node.DeclId {
        const start = if (default_at != .none) default_at else self.cursor.current();
        _ = self.cursor.advance();
        if (is_template and self.cursor.eat(.keyword_impl) == null) {
            // `template imp Label`: a misspelt `impl` is stepped over, so the
            // trait after it is still the one the template names.
            if (self.cursor.at(.identifier) and self.cursor.peekAt(1) == .identifier and self.nextOnThisLine(1)) _ = self.cursor.advance();
            try self.reportAt(.s_entry, self.cursor.current(), "expected `impl` after `template`", "a structural template is an impl recipe");
        }

        // Before the head, in the grammar a function's use. An implementation
        // stands for a family of head types, and the parameters are what the
        // head is applied to -- so they are read before the thing that applies
        // them, and are in scope in everything written after.
        const type_params = try self.parseTypeParams(.refused);

        var trait_ref: node.TraitRef = .{};
        var head: node.TypeRef = undefined;
        if (is_template) {
            trait_ref = try self.parseTraitRef("expected a trait name after `impl`", "a template names the trait it generates");
            head = .{ .at = trait_ref.name, .name = trait_ref.name, .args = trait_ref.args };
        } else if (self.cursor.at(.l_paren) or self.cursor.at(.keyword_borrow)) {
            head = try self.parseImplementationHead(true, false);
            if (self.cursor.eat(.keyword_for) != null) {
                try self.reportAt(.s_name, head.at, "expected a trait name before `for`", "only a named trait may precede `for`");
                trait_ref = .{ .name = head.name };
                head = try self.parseImplementationHead(true, true);
            }
        } else {
            const first = try self.parseTraitRef("expected a type name after `impl`", "an impl names the type it belongs to");
            if (self.cursor.eat(.keyword_for) != null) {
                trait_ref = first;
                head = try self.parseImplementationHead(true, true);
            } else {
                const first_name = if (first.path.len() == 0) first.name else first.path.start;
                if (first.path.len() != 0) {
                    try self.reportAt(.s_name, first.name, "an implementation head is a bare type name", "qualify the trait before `for`, not the implementing type");
                }
                head = .{ .at = first_name, .name = first_name, .args = first.args };
            }
        }
        const of = head.at;
        if (default_at != .none and trait_ref.name == .none) {
            try self.reportAt(.s_entry, default_at, "a default implementation must name a trait", "write the trait before `for`");
        }

        if (!is_template) {
            const parameter_head = head.kind == .named and head.args.len() == 0 and blk: {
                for (self.builder.typeParams(type_params)) |parameter| {
                    if (std.mem.eql(u8, self.cursor.textOf(head.name), self.cursor.textOf(parameter.name))) break :blk true;
                }
                break :blk false;
            };
            if (!parameter_head) {
                if (trait_ref.name == .none)
                    try self.refuseAnInherentHeadThatRepeatsAParameter(head, type_params)
                else
                    _ = try self.refuseAHeadThatIsNotItsParameters(.t_impl, head, type_params, true);
            }
        }

        var where_at = TokenId.none;
        var where_predicates = node.WherePredicateRange.empty;
        var template_requirements = node.TemplateRequirementRange.empty;
        if (self.cursor.eat(.keyword_where)) |at| {
            where_at = at;
            if (is_template) {
                template_requirements = try self.parseTemplateRequirements();
            } else {
                where_predicates = try self.parseWherePredicates();
            }
        }

        if (self.atDelegation()) {
            const via = self.cursor.advance();
            const target = try self.parseDelegationTarget();
            if (is_template) try self.reportAt(.s_entry, via, "a template does not delegate through a field", "write delegation on an implementation of a type");
            if (default_at != .none) try self.reportAt(.s_entry, via, "a default implementation cannot delegate through a field", "write a body for the default implementation");
            try self.endBodilessDecl("a delegated implementation ends after its field");
            const d = try self.implDecl(if (is_template) .template_impl else .impl_, start, head, trait_ref, type_params, where_at, where_predicates, template_requirements);
            self.builder.markDelegation(d, via, target);
            return d;
        }

        if (self.cursor.eat(.l_brace) == null) {
            try self.reportAt(.s_brace, self.cursor.current(), "expected `{`", "an impl lists what the type can do");
            return self.implDecl(if (is_template) .template_impl else .impl_, start, head, trait_ref, type_params, where_at, where_predicates, template_requirements);
        }

        while (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
            const before = self.cursor.current();

            const at = self.cursor.current();
            const visibility: node.Visibility = if (self.cursor.eat(.keyword_pub) != null)
                .pub_
            else if (self.cursor.eat(.keyword_internal) != null)
                .internal_
            else
                .private;

            // Read here for the reason `test` is, and refused for one of its
            // own: a foreign entry point is named by the module that declares
            // it, and a member is reached through the type it belongs to.
            if (self.cursor.eat(.keyword_export)) |export_at| {
                try self.reportAt(
                    .s_export,
                    export_at,
                    "an export does not sit in an impl",
                    "an impl holds what its type or its trait declares, and an export names a module's own entry point",
                );
            }

            // A test may sit inside an inherent impl, beside the members it
            // tests, and is a member of nothing there. In a trait
            // implementation, in a template or with visibility it is refused
            // by [S-Test].
            const is_benchmark = self.atBenchmark();
            if (is_benchmark) _ = self.cursor.advance();
            const is_test = is_benchmark or self.cursor.eat(.keyword_test) != null;
            const expects_trap = !is_benchmark and is_test and self.cursor.eat(.keyword_trap) != null;
            if (is_test) {
                if (is_template) {
                    try self.reportAt(
                        .s_test,
                        at,
                        if (is_benchmark) "a benchmark does not sit in a template" else "a test does not sit in a template",
                        if (is_benchmark) "a template is instantiated for types that satisfy it, and the compiler calls a benchmark" else "a template is instantiated for types that satisfy it, and the compiler calls a test",
                    );
                } else if (trait_ref.name != TokenId.none) {
                    try self.reportAt(
                        .s_test,
                        at,
                        if (is_benchmark) "a benchmark does not sit in a trait implementation" else "a test does not sit in a trait implementation",
                        "a trait implementation declares only what the trait requires",
                    );
                } else if (visibility != .private) {
                    try self.reportAt(
                        .s_test,
                        at,
                        if (is_benchmark) "a benchmark declares no visibility" else "a test declares no visibility",
                        if (is_benchmark) "the compiler writes the only call to a benchmark, so nothing can import it" else "the compiler writes the only call to a test, so nothing can import it",
                    );
                }
                if (!self.atTestName()) {
                    try self.reportAt(
                        .s_test,
                        at,
                        "a test is named by a string",
                        "write the test's name as a string after `test`",
                    );
                }
            }

            const settles_a_type = self.atAssociatedType();
            const declares_a_traversal = self.atTraversal();

            const declared: ?node.DeclId = if (is_test and self.atTestName())
                try self.parseCase(is_benchmark)
            else if (self.cursor.at(.keyword_fn))
                try self.parseFunction(.member)
            else if (self.atProjection())
                try self.parseProjection(.required)
            else if (self.atTraversal())
                try self.parseTraversal()
            else if (self.cursor.at(.keyword_let))
                try self.parseConstant()
            else if (settles_a_type)
                try self.parseAssociatedType(.answered)
            else
                null;

            if (settles_a_type) {
                // A declared type is a member of a trait, so an implementation
                // naming none has nothing to settle: written here it answers
                // no declaration, and is reached through neither namespace.
                if (trait_ref.name == TokenId.none) {
                    try self.reportAt(
                        .s_entry,
                        at,
                        "an inherent impl holds functions and constants",
                        "a declared type is a trait's, and this impl names no trait",
                    );
                }
                // No visibility of its own, for the reason a signature has
                // none: what an implementation supplies is the trait's, and is
                // reachable wherever the trait is.
                if (visibility != .private) {
                    try self.reportAt(
                        .s_entry,
                        at,
                        "a settled type carries no visibility",
                        "it is reachable wherever the trait it settles is",
                    );
                }
            }

            if (declares_a_traversal) {
                // A traversal answers no trait: it says how the type's own
                // places are walked, which is the type's to say and nobody
                // else's. Written under a trait it would be a member the trait
                // never declared, reachable through a namespace nothing looks
                // in.
                if (trait_ref.name != TokenId.none) {
                    try self.reportAt(
                        .s_entry,
                        at,
                        "a traversal is the type's own",
                        "write it in an impl naming only the type, which is where a walk looks for it",
                    );
                }
                // No visibility of its own, because nothing names it: a walk
                // finds it through the type, and a walk over a type reaches it
                // wherever the type does.
                if (visibility != .private) {
                    try self.reportAt(
                        .s_entry,
                        at,
                        "a traversal carries no visibility",
                        "a walk finds it through the type rather than by name",
                    );
                }
            }

            if (declared) |d| {
                self.builder.markVisibility(d, visibility, at);
                self.builder.markOwner(d, of);
                // A test answers no trait, refused here or not: it is a member
                // of nothing, so no trait's signatures are paired with it.
                if (!is_test) self.builder.markTrait(d, trait_ref);
                self.builder.markTest(d, is_test);
                if (is_benchmark) self.builder.markBenchmark(d);
                self.builder.markExpectedTrap(d, expects_trap);
            } else {
                // A `test` that names no string was reported where it was
                // read, and is one mistake.
                if (!is_test) try self.reportAt(.s_entry, at, "an impl holds functions, projections, traversals, constants and types", "expected `fn`, `proj`, `trav`, `let` or `type` here");
                while (!self.cursor.atEnd() and !self.cursor.at(.r_brace) and
                    !self.cursor.at(.keyword_fn) and !self.cursor.at(.keyword_let) and !self.atBenchmark() and
                    !self.atProjection() and !self.atTraversal() and !self.atAssociatedType() and
                    !(is_test and self.cursor.at(.l_brace)))
                {
                    _ = self.cursor.advance();
                }
                // The body of a test that names no string, skipped whole so
                // its `}` does not close the impl.
                if (is_test and self.cursor.at(.l_brace)) {
                    var depth: usize = 0;
                    while (!self.cursor.atEnd()) {
                        const tag = self.cursor.peek();
                        _ = self.cursor.advance();
                        if (tag == .l_brace) depth += 1;
                        if (tag == .r_brace) {
                            depth -= 1;
                            if (depth == 0) break;
                        }
                    }
                }
            }

            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        if (self.cursor.eat(.r_brace) == null) {
            try self.reportAt(.s_brace, self.cursor.current(), "expected `}`", "this impl is never closed");
        }
        return self.implDecl(if (is_template) .template_impl else .impl_, start, head, trait_ref, type_params, where_at, where_predicates, template_requirements);
    }

    /// A bare or module-qualified trait name and the arguments applied to it.
    fn parseTraitRef(self: *Parser, expected: []const u8, why: []const u8) std.mem.Allocator.Error!node.TraitRef {
        const first = self.cursor.current();
        if (self.cursor.eat(.identifier) == null) {
            try self.reportAt(.s_name, first, expected, why);
            return .{ .name = first };
        }

        var name = first;
        var last = first;
        var qualified = false;
        while (!self.regionEndsAtALineBreak() and self.cursor.eat(.dot) != null) {
            qualified = true;
            last = self.cursor.previousToken();
            name = self.cursor.current();
            if (self.cursor.eat(.identifier) == null) {
                try self.reportAt(.s_name, name, "expected a trait name after `.`", "a trait path ends at a name");
                break;
            }
            last = name;
        }

        return .{
            .name = name,
            .path = if (qualified) .{ .start = first, .end = TokenId.at(last.index() + 1) } else .empty,
            .args = if (self.cursor.at(.l_bracket)) try self.parseTypeArgs() else .empty,
        };
    }

    /// The named, Unit, tuple, borrow or callable type an implementation head
    /// may contain.
    ///
    /// A head is a complete written type even though it admits fewer forms than
    /// an annotation: arrays have no declaring module and are not coherence
    /// constructors source can implement. A callable type heads only the
    /// implementation of a trait, after `for`; the resolver admits it in the
    /// trait's own module alone.
    fn parseImplementationHead(
        self: *Parser,
        allow_unit: bool,
        after_for: bool,
    ) std.mem.Allocator.Error!node.TypeRef {
        const at = self.cursor.current();
        if (self.cursor.at(.identifier)) {
            _ = self.cursor.advance();
            return .{
                .at = at,
                .name = at,
                .args = if (self.cursor.at(.l_bracket)) try self.parseTypeArgs() else .empty,
            };
        }
        if (self.cursor.at(.keyword_borrow)) return self.parseWrittenType();
        if (after_for and self.startsCallableType()) return self.parseCallableType();
        if (after_for and self.cursor.at(.l_bracket)) return self.parseArrayType();
        if (allow_unit and self.cursor.at(.l_paren)) {
            const head = try self.parseUnitType();
            try self.refuseAGroupedHead(head, if (after_for) "an implementation names the type that satisfies the trait" else "an impl names the type it belongs to");
            return head;
        }

        try self.reportAt(
            .s_name,
            at,
            if (after_for) "expected a type name after `for`" else "expected a type name after `impl`",
            if (after_for) "an implementation names the type that satisfies the trait" else "an impl names the type it belongs to",
        );
        return .{ .at = at, .name = at };
    }

    /// A head written in parentheses is unit or a tuple, each a type of its
    /// own. `(T)` groups a type and names none, and no pass reads a name out
    /// of a group, so it is refused where it is written.
    fn refuseAGroupedHead(self: *Parser, head: node.TypeRef, label: []const u8) !void {
        if (head.kind != .grouped) return;
        try self.reportAt(.s_name, head.at, "expected a type name, `()` or a tuple; `(T)` groups a type", label);
    }

    test "a grouped type is refused as an implementation head" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        try testing.expectEqualSlices(?Code, &.{.s_name}, try codesOf(gpa, "trait Show {}\nimpl Show for (UInt8) {}\nfn main() -> UInt8 { 0 }\n"));
        try testing.expectEqualSlices(?Code, &.{.s_name}, try codesOf(gpa, "impl (UInt8) {}\nfn main() -> UInt8 { 0 }\n"));
        // A grouped tuple is refused the same way, and a head that names
        // nothing is not also held to applying its parameters.
        try testing.expectEqualSlices(?Code, &.{.s_name}, try codesOf(gpa, "trait Show {}\nimpl[A, B] Show for ((A, B)) {}\nfn main() -> UInt8 { 0 }\n"));
        // Unit and a tuple are heads of their own.
        try testing.expectEqualSlices(?Code, &.{}, try codesOf(gpa, "trait Show {}\nimpl Show for () {}\nimpl Show for (UInt8, Bool) {}\nfn main() -> UInt8 { 0 }\n"));
    }

    test "a callable type heads a trait implementation and no other impl" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        try testing.expectEqualSlices(?Code, &.{}, try codesOf(gpa, "trait Show {}\nimpl Show for fn(a: UInt8) -> UInt8 {}\nimpl Show for inout fn(inout a: UInt8) where carries() {}\nfn main() -> UInt8 { 0 }\n"));
        // An inherent block names a type and a derive names one the compiler
        // generates for, so neither takes a callable type.
        try testing.expect((try codesOf(gpa, "impl fn(a: UInt8) -> UInt8 {}\nfn main() -> UInt8 { 0 }\n")).len != 0);
    }

    /// A type's own implementation writes each declared parameter at most
    /// once in its head, at any depth: `impl[T, N] Chan[Send[T, N]]` is
    /// admitted, `impl[T] Pair[T, T]` and `impl[T] Pair[Option[T], T]` are
    /// not. A receiver then settles each parameter by reading the one
    /// position it stands in, with no second position to agree with. Its
    /// members belong to the instantiations the head matches, and a member
    /// name is declared once per constructor, so no two members compete for
    /// one call; a trait's coherence, which keys on the constructor, is what
    /// keeps a trait implementation's head to its bare parameters. A
    /// parameter the head never writes is left to the checker, which refuses
    /// every implementation parameter its key cannot recover.
    ///
    /// A parameter is found where a name stands in a type's position, the
    /// place a bare name resolves to the parameter it spells; the member half
    /// of `mem.SystemAllocator` is not such a place. **Bound:** the head's
    /// written types once per declared parameter.
    fn refuseAnInherentHeadThatRepeatsAParameter(
        self: *Parser,
        head: node.TypeRef,
        type_params: node.TypeParamRange,
    ) !void {
        for (self.builder.typeParams(type_params)) |parameter| {
            const spelling = self.cursor.textOf(parameter.name);
            var seen: usize = 0;
            const again = self.typeNameAfter(head, spelling, &seen, 1) orelse continue;
            try self.reportAt(
                .t_impl,
                again,
                try std.fmt.allocPrint(self.sink.arena, "`{s}` is written more than once in this implementation's head", .{spelling}),
                "a receiver settles each parameter from the one position it stands in; write it once",
            );
        }
    }

    /// The token where `spelling` stands in a type's position for the time
    /// after the first `skip`, counted in written order across `ref`'s
    /// arguments. `seen` carries the count.
    fn typeNameAfter(self: *Parser, ref: node.TypeRef, spelling: []const u8, seen: *usize, skip: usize) ?TokenId {
        for (self.builder.typeArgs(ref.args)) |argument| {
            if (self.typeNameIn(argument, spelling, seen, skip)) |at| return at;
        }
        return null;
    }

    /// The same, counting `ref` itself first: as a name, the base of a
    /// selection, or a callable's parameter or result type, and then its
    /// arguments.
    fn typeNameIn(self: *Parser, ref: node.TypeRef, spelling: []const u8, seen: *usize, skip: usize) ?TokenId {
        switch (ref.kind) {
            .named => if (ref.name != .none and std.mem.eql(u8, self.cursor.textOf(ref.name), spelling)) {
                if (seen.* == skip) return ref.name;
                seen.* += 1;
            },
            // A length names a length parameter where it is that name alone.
            .array, .length_argument => if (self.lengthNamed(ref.length)) |name| {
                if (std.mem.eql(u8, self.cursor.textOf(name), spelling)) {
                    if (seen.* == skip) return name;
                    seen.* += 1;
                }
            },
            .selection => if (ref.base != .none) {
                if (self.typeNameIn(self.builder.type_refs.items[ref.base.index()], spelling, seen, skip)) |at| return at;
            },
            .callable => if (ref.callable != .none) {
                const signature = self.builder.callable_types.items[ref.callable.index()];
                for (self.builder.params.items[signature.params.start..signature.params.end]) |param| {
                    if (self.typeNameIn(param.written, spelling, seen, skip)) |at| return at;
                }
                if (self.typeNameIn(signature.result, spelling, seen, skip)) |at| return at;
            },
            else => {},
        }
        return self.typeNameAfter(ref, spelling, seen, skip);
    }

    /// The name a written length is, where it is a name alone.
    fn lengthNamed(self: *Parser, length: ExprId) ?TokenId {
        if (length == ExprId.none or self.builder.exprTag(length) != .name_ref) return null;
        return self.builder.exprMain(length);
    }

    /// How many times `spelling` stands in a type's position inside `ref`: as
    /// a name, an argument, the base of a selection, or a callable's parameter
    /// or result type.
    fn typeNames(self: *Parser, ref: node.TypeRef, spelling: []const u8) usize {
        var count: usize = 0;
        _ = self.typeNameIn(ref, spelling, &count, std.math.maxInt(usize));
        return count;
    }

    /// Generic receiver arguments are distinct bare parameters in declaration
    /// order. Trait keys may determine parameters absent from the receiver;
    /// inherent implementations must determine every parameter from it.
    fn refuseAHeadThatIsNotItsParameters(
        self: *Parser,
        code: Code,
        head: node.TypeRef,
        type_params: node.TypeParamRange,
        allow_subset: bool,
    ) !bool {
        // A grouped head names nothing, and was refused where it was written;
        // what it applies is not a further question.
        if (head.kind == .grouped) return false;
        var array_arguments: [2]node.TypeRef = undefined;
        const applied = node.appliedHeadArguments(self.builder, head, &array_arguments);
        if (node.headAppliesItsParameters(&self.cursor, applied, self.builder.typeParams(type_params), allow_subset)) return true;

        try self.reportAt(
            code,
            head.at,
            if (code == .t_derive)
                "a derive's head is the constructor applied to its own parameters"
            else
                "an implementation's head is the constructor applied to its own parameters",
            if (allow_subset)
                "receiver arguments are distinct bare parameters in declaration order"
            else
                "each parameter appears here once, in the order it was declared",
        );
        return false;
    }

    const ParsedDeriveTraits = struct {
        range: node.DeriveTraitRange,
        open: TokenId = .none,
        close: TokenId = .none,
    };

    /// The traits of a derive, and the clause an attribute item writes after
    /// them before its `)`. `clause` is false for the refused standalone
    /// form, whose `for` and `where` follow the list.
    fn parseDeriveTraits(self: *Parser, clause: bool) std.mem.Allocator.Error!ParsedDeriveTraits {
        const start = self.builder.deriveTraitMark();
        const open = self.cursor.eat(.l_paren) orelse TokenId.none;

        while (!self.cursor.atEnd() and (open == .none or !self.cursor.at(.r_paren))) {
            if (open != .none and self.atDeclaration()) break;
            if (clause and open != .none and self.atDeriveClause()) {
                // The clause follows the last trait directly; a comma there
                // separates traits and promises another.
                if (self.builder.deriveTraitMark() != start) try self.reportAt(.s_params, self.justPassed(), "expected a trait after `,`", "write the clause right after the last trait, with no comma before it");
                break;
            }
            const before = self.cursor.current();
            const ref = try self.parseTraitRef("expected a trait name after `derive`", "a derive request names each capability it generates");
            if (self.cursor.current() == before) break;
            try self.builder.addDeriveTrait(.{
                .ref = ref,
                .tokens = .{ .start = if (ref.path.len() == 0) ref.name else ref.path.start, .end = self.cursor.current() },
            });

            if (open == .none) break;
            if (clause and self.atDeriveClause()) break;
            // What follows an entry before its `,` or `)` is not part of the
            // list. It is reported once, unless it is a token the lexer
            // refused and reported already, and stepped over as any list's
            // refused element is: to the next entry, the list's own closer,
            // or the line that begins the next declaration, which the
            // attribute is written for and which ends a list never closed.
            if (!self.cursor.atEnd() and !self.cursor.at(.comma) and !self.cursor.at(.r_paren) and !self.atDeclaration()) {
                const at = self.cursor.current();
                if (!self.cursor.at(.invalid)) try self.reportAt(.s_params, at, "expected `,` or `)`", "a grouped derive separates its traits with commas");
                self.stepOverElement(at);
                if (!self.cursor.at(.comma) and !self.cursor.at(.r_paren)) return .{
                    .range = .{ .start = start, .end = self.builder.deriveTraitMark() },
                    .open = open,
                    .close = .none,
                };
            }
            if (self.cursor.eat(.comma) == null) break;
        }

        if (clause and open != .none and self.atDeriveClause()) {
            const written = try self.parseDeriveClause();
            for (self.builder.derive_traits.items[start..]) |*entry| entry.clause = written;
        }

        var close = TokenId.none;
        if (open != .none) {
            close = self.cursor.eat(.r_paren) orelse value: {
                try self.reportAt(.s_params, self.cursor.current(), "expected `)`", "a grouped derive closes its trait list");
                break :value TokenId.none;
            };
        }
        return .{
            .range = .{ .start = start, .end = self.builder.deriveTraitMark() },
            .open = open,
            .close = close,
        };
    }

    fn atDeriveClause(self: *const Parser) bool {
        return self.cursor.at(.keyword_for) or self.cursor.at(.keyword_where);
    }

    /// `for Type[Args]` or `where P: B, ...`, written after a derive item's
    /// traits and before its `)`.
    fn parseDeriveClause(self: *Parser) std.mem.Allocator.Error!node.DeriveClause {
        if (self.cursor.eat(.keyword_where)) |keyword| {
            return .{ .kind = .environment, .keyword = keyword, .where_predicates = try self.parseWherePredicates() };
        }
        const keyword = self.cursor.advance();
        const target = self.cursor.current();
        var head: node.TypeRef = .{ .at = target, .name = target };
        if (self.cursor.at(.l_paren)) {
            head = try self.parseUnitType();
            try self.refuseAGroupedHead(head, "`for` names one application of the type the attribute is written on");
        } else {
            if (self.cursor.eat(.identifier) == null) {
                try self.reportAt(.s_name, target, "expected a type name after `for`", "`for` names one application of the type the attribute is written on");
                head = .{ .at = target, .name = .none };
            } else if (self.cursor.at(.l_bracket)) head.args = try self.parseTypeArgs();
        }
        return .{ .kind = .application, .keyword = keyword, .head = head };
    }

    /// A standalone `derive … for …`, which the language does not have: a
    /// derive is requested by `@derive(...)` on the type's declaration. It is
    /// read whole so the report covers it and its help can write the
    /// attribute that requests the same implementation, which is decided
    /// once the file's declarations are all read ([S-Derive]).
    fn parseRefusedDerive(self: *Parser, modified: bool) std.mem.Allocator.Error!node.DeclId {
        const start = self.cursor.advance();
        const errors_before = self.sink.error_count;
        const type_params = try self.parseTypeParams(.refused);
        const traits = try self.parseDeriveTraits(false);
        const for_at = self.cursor.eat(.keyword_for) orelse TokenId.none;
        const has_for = for_at != .none;
        if (!has_for) {
            try self.reportAt(.s_entry, self.cursor.current(), "expected `for`", "a derive request names the type receiving the implementation");
        }

        const target = self.cursor.current();
        var head: node.TypeRef = .{ .at = target, .name = .none };
        if (has_for and self.cursor.at(.l_paren)) {
            head = try self.parseUnitType();
        } else if (has_for and self.cursor.eat(.identifier) != null) {
            head.name = target;
            if (self.cursor.at(.l_bracket)) head.args = try self.parseTypeArgs();
        }

        var where_at = TokenId.none;
        var where_predicates = node.WherePredicateRange.empty;
        if (!self.cursor.precededByNewline()) {
            if (self.cursor.eat(.keyword_where)) |at| {
                where_at = at;
                where_predicates = try self.parseWherePredicates();
            }
        }
        const last = self.justPassed();

        try self.endBodilessDecl("this derive request ends here");
        const readable = self.sink.error_count == errors_before and head.name != .none and traits.range.len() != 0;
        const report = self.sink.items().len;
        try self.reportAt(.s_derive, start, "a derive is requested by `@derive(...)` on the declaration of the type it is for", "write `@derive(...)` above the type's declaration");
        if (self.sink.items().len != report) try self.refused_derives.append(self.gpa, .{
            .report = report,
            .keyword = start,
            .last = last,
            .type_params = type_params,
            .traits = traits,
            .head = head,
            .where_at = where_at,
            .readable = readable,
            .placeable = !modified,
        });
        // The refused request still requests what it names where that has
        // an attached meaning: the traits for every application, or for the
        // one its head writes. A program refused for the spelling is checked
        // as though it were written in place, so a use of what it would
        // derive reports nothing more. A request with a parameter only a
        // trait argument names, or with an environment for one application,
        // only has its names read.
        var derive_traits = node.DeriveTraitRange.empty;
        if (readable and head.kind == .named) {
            const params = self.builder.typeParams(type_params);
            const head_args = self.builder.typeArgs(head.args);
            var kind: node.DeriveClause.Kind = .inferred;
            if (params.len == 0 and head_args.len != 0) kind = if (where_at == .none) .application else .refused;
            if (params.len != 0) {
                for (params) |parameter| {
                    var applied = false;
                    for (head_args) |argument| {
                        if (self.argumentNamesParameter(argument, parameter.name)) applied = true;
                    }
                    if (!applied) kind = .refused;
                }
                for (self.builder.derive_traits.items[traits.range.start..traits.range.end]) |entry| {
                    if (entry.ref.args.len() != 0) kind = .refused;
                }
            }
            const named_head: node.TypeRef = if (kind == .application) head else .{ .at = head.at, .name = head.name };
            for (self.builder.derive_traits.items[traits.range.start..traits.range.end]) |*entry| {
                entry.clause = .{ .kind = kind, .keyword = if (kind == .application) for_at else TokenId.none, .head = named_head };
            }
            derive_traits = traits.range;
        }
        return self.builder.addDecl(.{
            .tag = .err,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = start,
            .derive_traits = derive_traits,
            // Kept so the resolver reads the names its bounds and
            // predicates write.
            .type_params = type_params,
            .where_predicates = where_predicates,
            .params = .{ .start = 0, .end = 0 },
            .returns = .{ .name = .none },
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    /// A standalone derive [S-Derive] refused, kept until the file's
    /// declarations are read so its help can name the type's declaration.
    const RefusedDerive = struct {
        report: usize,
        keyword: TokenId,
        /// The last token of the request, before any `;`.
        last: TokenId,
        type_params: node.TypeParamRange,
        traits: ParsedDeriveTraits,
        head: node.TypeRef,
        where_at: TokenId,
        /// Whether the request parsed without another error, so its parts
        /// can be copied into an attribute.
        readable: bool,
        /// Whether its line holds the request alone, with no attribute or
        /// modifier a removal would leave behind or take along.
        placeable: bool,
    };

    /// Writes the help, and where it can be placed the fix, of every
    /// standalone derive the file wrote: the `@derive(...)` that requests the
    /// same implementation, above the declaration of its type when this file
    /// declares it.
    ///
    /// **Bound:** one pass over the file's declarations to index its types by
    /// name, then each request's own tokens, and per trait and per bound it
    /// writes, the attribute items and the header of the one type it names.
    fn reviseRefusedDerives(self: *Parser, first_decl: u32) std.mem.Allocator.Error!void {
        if (self.refused_derives.items.len == 0) return;
        var types: std.StringHashMapUnmanaged(node.DeclId) = .empty;
        defer types.deinit(self.gpa);
        const tags = self.builder.decls.items(.tag);
        const names = self.builder.decls.items(.name);
        for (first_decl..self.builder.declMark()) |i| {
            switch (tags[i]) {
                .struct_, .enum_, .newtype => {},
                else => continue,
            }
            if (names[i] == .none or self.cursor.tags[names[i].index()] != .identifier) continue;
            const entry = try types.getOrPut(self.gpa, self.cursor.textOf(names[i]));
            if (!entry.found_existing) entry.value_ptr.* = node.DeclId.at(@intCast(i));
        }
        for (self.refused_derives.items) |refused| try self.reviseRefusedDerive(refused, &types);
    }

    fn reviseRefusedDerive(self: *Parser, refused: RefusedDerive, types: *const std.StringHashMapUnmanaged(node.DeclId)) std.mem.Allocator.Error!void {
        const arena = self.sink.arena;
        // A request whose head did not parse keeps the help it was reported
        // with, which names no declaration.
        if (refused.head.name == .none) return;
        const head_text = self.sourceOf(refused.head.at, self.headEnd(refused.head));
        const named = refused.head.kind == .named and refused.head.name != .none;
        const type_name = if (named) self.cursor.textOf(refused.head.name) else head_text;
        const target: ?node.DeclId = if (named) types.get(type_name) else null;
        const declaration = if (target) |d| try std.fmt.allocPrint(arena, "`{s} {s}`", .{ declarationKeyword(self.builder.decls.items(.tag)[d.index()]), type_name }) else try std.fmt.allocPrint(arena, "the declaration of `{s}`", .{type_name});

        var help: []const u8 = undefined;
        var edits: ?[]const Edit = null;
        if (!refused.readable) {
            help = try std.fmt.allocPrint(arena, "write `@derive(...)` above {s}", .{declaration});
        } else switch (try self.attachedSpelling(refused, target)) {
            .written => |written| {
                const merged = if (written.plain) if (target) |d| self.plainDeriveItem(d) else null else null;
                if (merged) |item| {
                    const at = if (item.name.index() > 0 and self.cursor.tags[item.name.index() - 1] == .at_sign) "@" else "";
                    help = try std.fmt.allocPrint(arena, "write `{s}` in `{s}{s}` above {s}", .{ written.traits, at, self.sourceOf(item.tokens.start, self.itemEnd(item)), declaration });
                    if (target != null and refused.placeable) edits = try self.mergedDeriveEdits(refused, item, written.traits);
                } else {
                    help = try std.fmt.allocPrint(arena, "write `{s}` above {s}", .{ written.text, declaration });
                    if (target) |d| if (refused.placeable) {
                        edits = try self.attachedDeriveEdits(refused, d, written.text);
                    };
                }
            },
            .already_derived => {
                help = try std.fmt.allocPrint(arena, "remove this request: {s} already derives what it names", .{declaration});
                if (refused.placeable) if (self.requestLine(refused)) |line| {
                    const removal = try arena.alloc(Edit, 1);
                    removal[0] = .{ .file = self.file, .span = line, .text = "" };
                    edits = removal;
                };
            },
            .binder_collides => |parameter| help = try std.fmt.allocPrint(arena, "write `@derive[...](...)` above {s}, with the binder `{s}` renamed: the type's own parameter is spelled `{s}`", .{ declaration, parameter, parameter }),
            .application_environment => help = "an attribute names one application with `for` and writes no `where` beside it; write this implementation with `impl`",
        }

        var reported = self.sink.items()[refused.report];
        const labels = try arena.dupe(Label, reported.labels);
        labels[0].message = help;
        reported.labels = labels;
        if (edits) |written_edits| {
            const fixes = try arena.alloc(Fix, 1);
            fixes[0] = .{ .kind = .attached_derive, .note = null, .edits = written_edits };
            reported.fixes = fixes;
        }
        try self.sink.revise(refused.report, reported);
    }

    /// The type's first `derive(...)` item with neither binders nor a clause,
    /// which a request for every application with no environment of its own
    /// joins rather than writing an item beside it.
    fn plainDeriveItem(self: *const Parser, d: node.DeclId) ?node.AttributeItem {
        const groups = self.builder.decl_attribute_groups.items[d.index()];
        for (self.builder.attribute_groups.items[groups.start..groups.end]) |group| {
            for (self.builder.attribute_items.items[group.items.start..group.items.end]) |item| {
                if (item.kind != .derive or item.derive_traits.len() == 0) continue;
                const clause = self.builder.derive_traits.items[item.derive_traits.start].clause;
                if (clause.kind == .inferred and clause.binders_open == .none) return item;
            }
        }
        return null;
    }

    /// The token after an attribute item's last one other than a comment.
    fn itemEnd(self: *const Parser, item: node.AttributeItem) TokenId {
        var end = item.tokens.end.index();
        while (end > item.tokens.start.index() and self.cursor.tags[end - 1].isTrivia()) end -= 1;
        return TokenId.at(end);
    }

    /// A derive entry's tokens without the comments after it.
    fn entryTokens(self: *const Parser, entry: node.DeriveTrait) TokenRange {
        var end = entry.tokens.end.index();
        while (end > entry.tokens.start.index() and self.cursor.tags[end - 1].isTrivia()) end -= 1;
        return .{ .start = entry.tokens.start, .end = TokenId.at(end) };
    }

    /// Whether an attribute of the type's declaration already requests the
    /// trait `entry` names, as the request does: for every application, or
    /// for the application whose compact spelling is `application`. A trait
    /// with arguments is a request of its own for each argument list.
    fn attributeDerives(self: *const Parser, d: node.DeclId, entry: node.DeriveTrait, application: ?[]const u8) std.mem.Allocator.Error!bool {
        if (entry.ref.args.len() != 0) return false;
        var name: std.ArrayList(u8) = .empty;
        try self.appendCompact(&name, self.entryTokens(entry), &.{}, &.{});
        const groups = self.builder.decl_attribute_groups.items[d.index()];
        for (self.builder.attribute_groups.items[groups.start..groups.end]) |group| {
            for (self.builder.attribute_items.items[group.items.start..group.items.end]) |item| {
                if (item.kind != .derive) continue;
                for (self.builder.derive_traits.items[item.derive_traits.start..item.derive_traits.end]) |theirs| {
                    if (theirs.ref.args.len() != 0 or theirs.clause.kind == .refused) continue;
                    var their_name: std.ArrayList(u8) = .empty;
                    try self.appendCompact(&their_name, self.entryTokens(theirs), &.{}, &.{});
                    if (!std.mem.eql(u8, name.items, their_name.items)) continue;
                    const theirs_applied = theirs.clause.kind == .application;
                    if (application) |head| {
                        if (!theirs_applied or theirs.clause.head.kind != .named) continue;
                        var their_head: std.ArrayList(u8) = .empty;
                        try self.appendCompact(&their_head, .{ .start = theirs.clause.head.at, .end = self.headEnd(theirs.clause.head) }, &.{}, &.{});
                        if (std.mem.eql(u8, head, their_head.items)) return true;
                    } else if (!theirs_applied) return true;
                }
            }
        }
        return false;
    }

    fn declarationKeyword(tag: node.Decl.Tag) []const u8 {
        return switch (tag) {
            .struct_ => "struct",
            .enum_ => "enum",
            else => "type",
        };
    }

    const AttachedSpelling = union(enum) {
        written: struct {
            /// The whole attribute.
            text: []const u8,
            /// Its traits alone, separated by `, `.
            traits: []const u8,
            /// Whether it writes neither binders nor a clause.
            plain: bool,
        },
        /// Every trait it names is already requested the same way by an
        /// attribute of the type.
        already_derived,
        /// A parameter only a trait argument names, spelled as one of the
        /// type's own, which a binder cannot be.
        binder_collides: []const u8,
        /// A request for one application that also writes `where`.
        application_environment,
    };

    /// The `@derive(...)` requesting what a standalone request did. A
    /// request declaring no parameter and applying its head names one
    /// application, `for`; one with parameters is the family, with its
    /// parameters read as the type's own in the same positions and those
    /// its head does not apply written as binders, and states its
    /// environment with `where` unless every bound it writes is one the
    /// type's declaration already writes.
    fn attachedSpelling(self: *Parser, refused: RefusedDerive, target: ?node.DeclId) std.mem.Allocator.Error!AttachedSpelling {
        const arena = self.sink.arena;
        const entries = self.builder.derive_traits.items[refused.traits.range.start..refused.traits.range.end];
        const params = self.builder.typeParams(refused.type_params);
        const head_args = self.builder.typeArgs(refused.head.args);
        const applied = params.len == 0 and (head_args.len != 0 or refused.head.kind != .named);
        if (applied and refused.where_at != .none) return .application_environment;
        // A trait an attribute of the type already requests the same way is
        // left out, so the attribute written requests each trait once.
        var application: ?[]const u8 = null;
        if (applied) {
            var head: std.ArrayList(u8) = .empty;
            try self.appendCompact(&head, .{ .start = refused.head.at, .end = self.headEnd(refused.head) }, &.{}, &.{});
            application = head.items;
        }
        const derived = try arena.alloc(bool, entries.len);
        var kept: usize = 0;
        for (entries, derived) |entry, *already| {
            already.* = if (target) |d| try self.attributeDerives(d, entry, application) else false;
            if (!already.*) kept += 1;
        }
        if (kept == 0) return .already_derived;

        if (params.len == 0) {
            var traits: std.ArrayList(u8) = .empty;
            for (entries, derived) |entry, already| {
                if (already) continue;
                if (traits.items.len != 0) try traits.appendSlice(arena, ", ");
                const tokens = self.entryTokens(entry);
                try traits.appendSlice(arena, self.sourceOf(tokens.start, tokens.end));
            }
            var text: std.ArrayList(u8) = .empty;
            try text.appendSlice(arena, "@derive(");
            try text.appendSlice(arena, traits.items);
            var plain = true;
            if (applied) {
                try text.appendSlice(arena, " for ");
                try text.appendSlice(arena, self.sourceOf(refused.head.at, self.headEnd(refused.head)));
                plain = false;
            } else if (refused.where_at != .none) {
                var predicates: std.ArrayList(u8) = .empty;
                try self.appendUndeclaredPredicates(&predicates, refused, target, &.{}, &.{});
                if (predicates.items.len != 0) {
                    try text.appendSlice(arena, " where ");
                    try text.appendSlice(arena, predicates.items);
                    plain = false;
                }
            }
            try text.append(arena, ')');
            return .{ .written = .{ .text = text.items, .traits = traits.items, .plain = plain } };
        }

        // Each parameter the head applies is read as the type's parameter in
        // that position: the declaration's own name where this file declares
        // the type, and the request's otherwise. A parameter the head does
        // not apply is one only the traits' arguments name, and becomes a
        // binder under its own name.
        const target_params: []const node.TypeParam = if (target) |d| self.builder.typeParams(self.builder.decls.items(.type_params)[d.index()]) else &.{};
        const from = try arena.alloc([]const u8, params.len);
        const to = try arena.alloc([]const u8, params.len);
        const position = try arena.alloc(?usize, params.len);
        for (params, from, to, position) |parameter, *f, *t, *p| {
            f.* = self.cursor.textOf(parameter.name);
            t.* = f.*;
            p.* = null;
            for (head_args, 0..) |argument, i| {
                if (self.argumentNamesParameter(argument, parameter.name)) {
                    p.* = i;
                    if (i < target_params.len) t.* = self.cursor.textOf(target_params[i].name);
                }
            }
        }
        for (params, position, from) |_, p, name| {
            if (p != null) continue;
            for (to, position) |other, q| {
                if (q != null and std.mem.eql(u8, other, name)) return .{ .binder_collides = name };
            }
        }

        var binders: std.ArrayList(u8) = .empty;
        var predicates: std.ArrayList(u8) = .empty;
        for (params, position, to) |parameter, p, name| {
            const bounds = self.boundTokens(parameter);
            var rendered: std.ArrayList(u8) = .empty;
            if (p == null) {
                if (bounds) |range| try self.appendRenamed(&rendered, range.start, range.end, from, to);
                if (binders.items.len != 0) try binders.appendSlice(arena, ", ");
                try binders.appendSlice(arena, name);
                if (bounds != null) {
                    try binders.appendSlice(arena, ": ");
                    try binders.appendSlice(arena, rendered.items);
                }
                continue;
            }
            const range = bounds orelse continue;
            try self.appendUndeclaredBounds(&rendered, range, if (p.? < target_params.len) .{ .decl = target.?, .position = p.? } else null, from, to);
            if (rendered.items.len == 0) continue;
            if (predicates.items.len != 0) try predicates.appendSlice(arena, ", ");
            try predicates.appendSlice(arena, name);
            try predicates.appendSlice(arena, ": ");
            try predicates.appendSlice(arena, rendered.items);
        }
        if (refused.where_at != .none) try self.appendUndeclaredPredicates(&predicates, refused, target, from, to);

        var traits: std.ArrayList(u8) = .empty;
        for (entries, derived) |entry, already| {
            if (already) continue;
            if (traits.items.len != 0) try traits.appendSlice(arena, ", ");
            const tokens = self.entryTokens(entry);
            try self.appendRenamed(&traits, tokens.start, tokens.end, from, to);
        }
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(arena, "@derive");
        if (binders.items.len != 0) {
            try text.append(arena, '[');
            try text.appendSlice(arena, binders.items);
            try text.append(arena, ']');
        }
        try text.append(arena, '(');
        try text.appendSlice(arena, traits.items);
        if (predicates.items.len != 0) {
            try text.appendSlice(arena, " where ");
            try text.appendSlice(arena, predicates.items);
        }
        try text.append(arena, ')');
        return .{ .written = .{ .text = text.items, .traits = traits.items, .plain = binders.items.len == 0 and predicates.items.len == 0 } };
    }

    /// A parameter of a type's declaration, by its position.
    const DeclaredParameter = struct { decl: node.DeclId, position: usize };

    /// Appends the request's `where` predicates, renamed, each less the
    /// bounds the type's declaration already writes on the parameter it
    /// names alone; a predicate left with no bound is dropped. Separated
    /// from what `out` already holds by `, `.
    fn appendUndeclaredPredicates(self: *const Parser, out: *std.ArrayList(u8), refused: RefusedDerive, target: ?node.DeclId, from: []const []const u8, to: []const []const u8) std.mem.Allocator.Error!void {
        const arena = self.sink.arena;
        const target_params: []const node.TypeParam = if (target) |d| self.builder.typeParams(self.builder.decls.items(.type_params)[d.index()]) else &.{};
        var predicates = self.topLevelSplit(.{ .start = TokenId.at(refused.where_at.index() + 1), .end = TokenId.at(refused.last.index() + 1) }, .comma);
        while (predicates.next()) |predicate| {
            const colon = self.topLevelFind(predicate, .colon) orelse {
                if (out.items.len != 0) try out.appendSlice(arena, ", ");
                try self.appendRenamed(out, predicate.start, predicate.end, from, to);
                continue;
            };
            const subject: TokenRange = .{ .start = predicate.start, .end = colon };
            var subject_text: std.ArrayList(u8) = .empty;
            try self.appendRenamed(&subject_text, subject.start, subject.end, from, to);
            var declared: ?DeclaredParameter = null;
            for (target_params, 0..) |parameter, i| {
                if (std.mem.eql(u8, self.cursor.textOf(parameter.name), subject_text.items)) declared = .{ .decl = target.?, .position = i };
            }
            var bounds: std.ArrayList(u8) = .empty;
            try self.appendUndeclaredBounds(&bounds, .{ .start = TokenId.at(colon.index() + 1), .end = predicate.end }, declared, from, to);
            if (bounds.items.len == 0) continue;
            if (out.items.len != 0) try out.appendSlice(arena, ", ");
            try out.appendSlice(arena, subject_text.items);
            try out.appendSlice(arena, ": ");
            try out.appendSlice(arena, bounds.items);
        }
    }

    /// Appends each bound of `range`, renamed and joined by ` + `, that the
    /// declaration does not already write on `declared`: after the
    /// parameter's `:`, or in a `where` predicate naming it alone. Bounds
    /// compare by their tokens, so spacing does not tell two apart.
    fn appendUndeclaredBounds(self: *const Parser, out: *std.ArrayList(u8), range: TokenRange, declared: ?DeclaredParameter, from: []const []const u8, to: []const []const u8) std.mem.Allocator.Error!void {
        const arena = self.sink.arena;
        var bounds = self.topLevelSplit(range, .plus);
        while (bounds.next()) |bound| {
            var compact: std.ArrayList(u8) = .empty;
            try self.appendCompact(&compact, bound, from, to);
            if (compact.items.len == 0) continue;
            if (declared) |parameter| {
                if (try self.declarationWritesBound(parameter, compact.items)) continue;
            }
            if (out.items.len != 0) try out.appendSlice(arena, " + ");
            try self.appendRenamed(out, bound.start, bound.end, from, to);
        }
    }

    /// Whether the declaration writes `bound`, in its compact spelling, on
    /// the parameter: after the parameter's `:`, or in a predicate of its
    /// `where` whose subject is the parameter alone.
    fn declarationWritesBound(self: *const Parser, parameter: DeclaredParameter, bound: []const u8) std.mem.Allocator.Error!bool {
        const d = parameter.decl.index();
        const own = self.builder.typeParams(self.builder.decls.items(.type_params)[d])[parameter.position];
        const name = self.cursor.textOf(own.name);
        if (self.boundTokens(own)) |range| {
            if (try self.boundsInclude(range, bound)) return true;
        }
        const where_at = self.builder.decls.items(.where_at)[d];
        if (where_at == .none) return false;
        const decl_end = self.builder.decls.items(.token_range)[d].end;
        var end = where_at.index() + 1;
        var depth: i32 = 0;
        while (end < decl_end.index()) : (end += 1) {
            const tag = self.cursor.tags[end];
            if (depth == 0 and (tag == .l_brace or tag == .semicolon)) break;
            depth += tag.nesting();
        }
        var predicates = self.topLevelSplit(.{ .start = TokenId.at(where_at.index() + 1), .end = TokenId.at(@intCast(end)) }, .comma);
        while (predicates.next()) |predicate| {
            const colon = self.topLevelFind(predicate, .colon) orelse continue;
            var subject: std.ArrayList(u8) = .empty;
            try self.appendCompact(&subject, .{ .start = predicate.start, .end = colon }, &.{}, &.{});
            if (!std.mem.eql(u8, subject.items, name)) continue;
            if (try self.boundsInclude(.{ .start = TokenId.at(colon.index() + 1), .end = predicate.end }, bound)) return true;
        }
        return false;
    }

    fn boundsInclude(self: *const Parser, range: TokenRange, bound: []const u8) std.mem.Allocator.Error!bool {
        var bounds = self.topLevelSplit(range, .plus);
        while (bounds.next()) |written| {
            var compact: std.ArrayList(u8) = .empty;
            try self.appendCompact(&compact, written, &.{}, &.{});
            if (std.mem.eql(u8, compact.items, bound)) return true;
        }
        return false;
    }

    /// Appends the texts of the tokens of `range`, renamed as
    /// `appendRenamed` does, with no comment and nothing between them.
    fn appendCompact(self: *const Parser, out: *std.ArrayList(u8), range: TokenRange, from: []const []const u8, to: []const []const u8) std.mem.Allocator.Error!void {
        for (range.start.index()..range.end.index()) |i| {
            if (self.cursor.tags[i].isTrivia()) continue;
            try self.appendRenamed(out, TokenId.at(@intCast(i)), TokenId.at(@intCast(i + 1)), from, to);
        }
    }

    /// The first `tag` outside brackets in `range`.
    fn topLevelFind(self: *const Parser, range: TokenRange, tag: Tag) ?TokenId {
        var depth: i32 = 0;
        for (range.start.index()..range.end.index()) |i| {
            if (depth == 0 and self.cursor.tags[i] == tag) return TokenId.at(@intCast(i));
            depth += self.cursor.tags[i].nesting();
        }
        return null;
    }

    /// The parts of `range` between the `separator`s outside brackets, each
    /// without the comments and the trailing empty part around it.
    fn topLevelSplit(self: *const Parser, range: TokenRange, separator: Tag) TopLevelParts {
        return .{ .tags = self.cursor.tags, .at = range.start.index(), .end = range.end.index(), .separator = separator };
    }

    const TopLevelParts = struct {
        tags: []const Tag,
        at: u32,
        end: u32,
        separator: Tag,

        fn next(self: *TopLevelParts) ?TokenRange {
            while (self.at < self.end) {
                var start = self.at;
                var depth: i32 = 0;
                var stop = start;
                while (stop < self.end) : (stop += 1) {
                    if (depth == 0 and self.tags[stop] == self.separator) break;
                    depth += self.tags[stop].nesting();
                }
                self.at = stop + 1;
                var last = stop;
                while (start < last and self.tags[start].isTrivia()) start += 1;
                while (last > start and self.tags[last - 1].isTrivia()) last -= 1;
                if (last > start) return .{ .start = TokenId.at(start), .end = TokenId.at(last) };
            }
            return null;
        }
    };

    /// Whether a head argument is the parameter's bare type or length name.
    fn argumentNamesParameter(self: *const Parser, argument: node.TypeRef, name: TokenId) bool {
        return (argument.kind == .named or argument.kind == .length_argument) and
            argument.args.len() == 0 and argument.name != .none and
            std.mem.eql(u8, self.cursor.textOf(argument.name), self.cursor.textOf(name));
    }

    /// The tokens of a parameter's bounds, after its `:` and before a `,`,
    /// `=` or `]` outside brackets, or null where it writes none.
    fn boundTokens(self: *const Parser, parameter: node.TypeParam) ?TokenRange {
        if (parameter.bounds.len() == 0) return null;
        var at = parameter.name.index() + 1;
        while (at < self.cursor.tags.len and self.cursor.tags[at].isTrivia()) at += 1;
        if (at >= self.cursor.tags.len or self.cursor.tags[at] != .colon) return null;
        const start = at + 1;
        var depth: u32 = 0;
        var end = start;
        while (end < self.cursor.tags.len) : (end += 1) {
            switch (self.cursor.tags[end]) {
                .l_bracket, .l_paren => depth += 1,
                .r_bracket, .r_paren => {
                    if (depth == 0) break;
                    depth -= 1;
                },
                .comma, .equal => if (depth == 0) break,
                else => {},
            }
        }
        return .{ .start = TokenId.at(@intCast(start)), .end = TokenId.at(@intCast(end)) };
    }

    /// The token after the last one a written head occupies.
    fn headEnd(self: *const Parser, head: node.TypeRef) TokenId {
        if (head.kind != .named) return TokenId.at(head.name.index() + 1);
        const args = self.builder.typeArgs(head.args);
        if (args.len == 0) return TokenId.at(head.name.index() + 1);
        // The bracket closing the arguments follows the last one's tokens.
        var at = head.name.index() + 1;
        var depth: u32 = 0;
        while (at < self.cursor.tags.len) : (at += 1) {
            switch (self.cursor.tags[at]) {
                .l_bracket => depth += 1,
                .r_bracket => {
                    depth -= 1;
                    if (depth == 0) return TokenId.at(at + 1);
                },
                else => {},
            }
        }
        return TokenId.at(@intCast(self.cursor.tags.len));
    }

    /// The source text from `start` up to the token `end`, exclusive.
    fn sourceOf(self: *const Parser, start: TokenId, end: TokenId) []const u8 {
        if (end.index() <= start.index()) return "";
        return self.cursor.source[self.cursor.spans[start.index()].start..self.cursor.spans[end.index() - 1].end];
    }

    /// Appends the source of `[start, end)` with each identifier spelled as
    /// one of `from` written as the matching name of `to`, except where it
    /// is selected after a `.`.
    fn appendRenamed(self: *const Parser, out: *std.ArrayList(u8), start: TokenId, end: TokenId, from: []const []const u8, to: []const []const u8) std.mem.Allocator.Error!void {
        if (end.index() <= start.index()) return;
        var position = self.cursor.spans[start.index()].start;
        for (start.index()..end.index()) |i| {
            const span = self.cursor.spans[i];
            try out.appendSlice(self.sink.arena, self.cursor.source[position..span.start]);
            const written = self.cursor.source[span.start..span.end];
            var spelled = written;
            if (self.cursor.tags[i] == .identifier and (i == 0 or self.cursor.tags[i - 1] != .dot)) {
                for (from, to) |f, t| if (std.mem.eql(u8, f, written)) {
                    spelled = t;
                    break;
                };
            }
            try out.appendSlice(self.sink.arena, spelled);
            position = span.end;
        }
    }

    /// The span of the standalone request's line, its newline included, or
    /// null where the line holds other source too.
    fn requestLine(self: *const Parser, refused: RefusedDerive) ?Span {
        const source = self.cursor.source;
        const removed_start = lineStart(source, self.cursor.spans[refused.keyword.index()].start);
        if (!blank(source[removed_start..self.cursor.spans[refused.keyword.index()].start])) return null;
        var removed_end = self.cursor.spans[refused.last.index()].end;
        while (removed_end < source.len and (source[removed_end] == ' ' or source[removed_end] == '\t' or source[removed_end] == ';' or source[removed_end] == '\r')) removed_end += 1;
        if (removed_end < source.len and source[removed_end] != '\n') return null;
        if (removed_end < source.len) removed_end += 1;
        return .{ .start = @intCast(removed_start), .end = @intCast(removed_end) };
    }

    /// The edits writing `attribute` on its own line above the declaration
    /// `d` and removing the standalone request's line, or null where the
    /// request shares a line with other source.
    fn attachedDeriveEdits(self: *const Parser, refused: RefusedDerive, d: node.DeclId, attribute: []const u8) std.mem.Allocator.Error!?[]const Edit {
        const source = self.cursor.source;
        const removed = self.requestLine(refused) orelse return null;

        const groups = self.builder.decl_attribute_groups.items[d.index()];
        var first = self.builder.decls.items(.token_range)[d.index()].start;
        if (groups.len() != 0) first = self.builder.attribute_groups.items[groups.start].at;
        const inserted_at = lineStart(source, self.cursor.spans[first.index()].start);
        const indentation = source[inserted_at..self.cursor.spans[first.index()].start];
        if (!blank(indentation)) return null;
        const line = try std.fmt.allocPrint(self.sink.arena, "{s}{s}\n", .{ indentation, attribute });

        const file = self.file;
        if (removed.end == inserted_at) {
            const edits = try self.sink.arena.alloc(Edit, 1);
            edits[0] = .{ .file = file, .span = removed, .text = line };
            return edits;
        }
        const edits = try self.sink.arena.alloc(Edit, 2);
        edits[0] = .{ .file = file, .span = .{ .start = @intCast(inserted_at), .end = @intCast(inserted_at) }, .text = line };
        edits[1] = .{ .file = file, .span = removed, .text = "" };
        return edits;
    }

    /// The edits writing `traits` after the last trait of the type's
    /// `derive(...)` item and removing the standalone request's line, or
    /// null where the request shares a line with other source.
    fn mergedDeriveEdits(self: *const Parser, refused: RefusedDerive, item: node.AttributeItem, traits: []const u8) std.mem.Allocator.Error!?[]const Edit {
        const removed = self.requestLine(refused) orelse return null;
        const last = self.entryTokens(self.builder.derive_traits.items[item.derive_traits.end - 1]);
        const after: u32 = @intCast(self.cursor.spans[last.end.index() - 1].end);
        const edits = try self.sink.arena.alloc(Edit, 2);
        edits[0] = .{ .file = self.file, .span = .{ .start = after, .end = after }, .text = try std.fmt.allocPrint(self.sink.arena, ", {s}", .{traits}) };
        edits[1] = .{ .file = self.file, .span = removed, .text = "" };
        return edits;
    }

    fn lineStart(source: []const u8, at: usize) usize {
        var start = at;
        while (start > 0 and source[start - 1] != '\n') start -= 1;
        return start;
    }

    fn blank(text: []const u8) bool {
        for (text) |c| if (c != ' ' and c != '\t') return false;
        return true;
    }

    /// `trait Name { fn f(…) -> T }`.
    ///
    /// Its signatures are owned by it, exactly as an `impl`'s members are owned
    /// by the type they belong to -- so a trait's namespace is the mechanism a
    /// type's already is, and nothing downstream needs a case for it.
    fn parseTrait(self: *Parser, derived: bool) std.mem.Allocator.Error!node.DeclId {
        const start = self.cursor.current();
        _ = self.cursor.advance();

        const name = self.cursor.current();
        _ = try self.expectName(.s_name, "expected a name after `trait`", "a trait declares a name");

        // A trait may be generic on its own account, which is what lets one
        // relate two types. Its parameters are in scope in every signature it
        // declares, so they are read before the brace those are written after.
        const type_params = try self.parseTypeParams(.refused);

        // The reader every other bound position uses, so a trait's own bound is
        // a `+`-separated list without a second grammar for it, and a trait
        // named twice in one is one bound on the reading a type parameter's
        // duplicate already gets.
        const bounds = try self.parseBounds();

        var where_at = TokenId.none;
        var where_predicates = node.WherePredicateRange.empty;
        if (self.cursor.eat(.keyword_where)) |at| {
            where_at = at;
            where_predicates = try self.parseWherePredicates();
        }

        if (self.cursor.eat(.l_brace) == null) {
            try self.reportAt(.s_brace, self.cursor.current(), "expected `{`", "a trait lists what it requires");
            return self.traitDecl(start, name, type_params, bounds, where_at, where_predicates);
        }

        const first = self.builder.fieldMark();
        while (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
            const before = self.cursor.current();
            const annotation_start: u32 = @intCast(self.builder.annotations.items.len);
            while (self.atSiteAnnotation()) try self.parseSiteAnnotation();
            const annotation_end: u32 = @intCast(self.builder.annotations.items.len);
            const at = self.cursor.current();

            // A test may sit in a trait, beside the provided operation it
            // tests, and is a member of nothing there, as in an inherent
            // `impl`. Visibility is read only before `test`, where [S-Test]
            // refuses it, and before `export`; before anything else it is no
            // member a trait holds.
            //
            // `export`, after any visibility, is refused by [S-Export] as in
            // an `impl`, and what follows it is read as written.
            const has_visibility = self.cursor.at(.keyword_pub) or self.cursor.at(.keyword_internal);
            const after_visibility: u32 = @intFromBool(has_visibility);
            const exports = self.cursor.peekAt(after_visibility) == .keyword_export;
            const visible = has_visibility and
                (exports or self.cursor.peekAt(after_visibility) == .keyword_test or
                    self.atBenchmarkAfterVisibility());
            if (visible) _ = self.cursor.advance();
            const exported = self.cursor.eat(.keyword_export);
            if (exported) |export_at| {
                try self.reportAt(
                    .s_export,
                    export_at,
                    "an export does not sit in a trait",
                    "a trait declares what its implementations supply, and an export names a module's own entry point",
                );
            }
            const is_benchmark = self.atBenchmark();
            if (is_benchmark) _ = self.cursor.advance();
            const is_test = is_benchmark or self.cursor.eat(.keyword_test) != null;
            const expects_trap = !is_benchmark and is_test and self.cursor.eat(.keyword_trap) != null;
            if (is_test) {
                if (visible) {
                    try self.reportAt(
                        .s_test,
                        at,
                        if (is_benchmark) "a benchmark declares no visibility" else "a test declares no visibility",
                        if (is_benchmark) "the compiler writes the only call to a benchmark, so nothing can import it" else "the compiler writes the only call to a test, so nothing can import it",
                    );
                }
                if (!self.atTestName()) {
                    try self.reportAt(
                        .s_test,
                        at,
                        "a test is named by a string",
                        "write the test's name as a string after `test`",
                    );
                }
            }

            // Only a test's name is marked a test. Whatever else follows a
            // `test` was refused above and stays the member it is, so nothing
            // reports it again as a test or as a name nothing uses.
            const at_test_name = is_test and self.atTestName();
            var result_end = TokenId.none;
            const declared: ?node.DeclId = if (at_test_name)
                try self.parseCase(is_benchmark)
            else if (self.cursor.at(.keyword_fn))
                try self.parseSignature(&result_end)
            else if (self.atProjection())
                try self.parseProjection(.signature)
            else if (self.atAssociatedType())
                try self.parseAssociatedType(.asked)
            else
                null;

            if (declared) |d| {
                const params = self.builder.decls.items(.params)[d.index()];
                const has_parameter_metadata = for (self.builder.params.items[params.start..params.end]) |parameter| {
                    if (parameter.annotations.len() != 0) break true;
                } else false;
                if (self.builder.decls.items(.tag)[d.index()] == .function and !at_test_name and (derived or annotation_end != annotation_start or has_parameter_metadata)) {
                    const annotations: node.AnnotationRange = .{ .start = annotation_start, .end = annotation_end };
                    self.builder.decls.items(.annotations)[d.index()] = annotations;
                    const result = self.builder.decls.items(.returns)[d.index()];
                    try self.builder.addField(.{
                        .signature = d,
                        .name = self.builder.decls.items(.name)[d.index()],
                        .annotations = annotations,
                        .written = result,
                        .type_end = result_end,
                    });
                } else if (annotation_start != annotation_end) {
                    try self.reportAt(.s_entry, before, "method annotations belong on signatures", "place the annotation before a function signature");
                }
                // No visibility of its own. Every signature is reachable
                // wherever the trait is -- a trait with a requirement nobody
                // outside could see would be one nobody outside could
                // implement -- so `pub` on one would say nothing.
                self.builder.markVisibility(d, .private, at);
                self.builder.markOwner(d, name);
                self.builder.markTest(d, at_test_name);
                if (is_benchmark and at_test_name) self.builder.markBenchmark(d);
                self.builder.markExpectedTrap(d, at_test_name and expects_trap);
            } else {
                // A `test` followed by no function was reported where it was
                // read, and is one mistake, as is an `export` the trait's
                // braces close after.
                const export_ends_it = exported != null and (self.cursor.atEnd() or self.cursor.at(.r_brace));
                if (!is_test and !export_ends_it) try self.reportAt(.t_impl, at, "a trait holds signatures, projections, types and tests", "expected `fn`, `proj`, `type` or `test` here");
                // Braces opened by what is skipped are skipped with it, so
                // the `}` of a `struct` written here does not close the trait.
                var depth: usize = 0;
                while (!self.cursor.atEnd()) {
                    if (depth == 0 and (self.cursor.at(.r_brace) or self.cursor.at(.keyword_fn) or
                        self.cursor.at(.keyword_test) or self.atBenchmark() or self.atProjection() or self.atAssociatedType())) break;
                    if (self.cursor.at(.l_brace)) depth += 1;
                    if (self.cursor.at(.r_brace)) depth -= 1;
                    _ = self.cursor.advance();
                }
            }

            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        if (self.cursor.eat(.r_brace) == null) {
            try self.reportAt(.s_brace, self.cursor.current(), "expected `}`", "this trait is never closed");
        }
        const trait = try self.traitDecl(start, name, type_params, bounds, where_at, where_predicates);
        self.builder.decls.items(.fields)[trait.index()] = .{ .start = first, .end = self.builder.fieldMark() };
        return trait;
    }

    /// Whether a member begins with `type`.
    ///
    /// `type` is not in the keyword table. Inside a trait or an implementation
    /// a member begins with `fn`, `let` or `type` and with nothing else, so
    /// the position tells one from a name -- and reserving the word would cost
    /// every program that wanted an ordinary noun for a binding.
    ///
    /// The name after it is what makes it a member: a lone `type` is a name
    /// written where no member can begin, and is reported as one.
    fn atAssociatedType(self: *const Parser) bool {
        return self.atContextualMember(token.contextual_words.declared_type);
    }

    /// Whether a member begins with `proj`.
    ///
    /// Contextual for the reason `type` is, and read the same way: the word
    /// followed by the name it introduces. A lone `proj` is a name written
    /// where no member can begin, and the braces it sits in report it as that.
    fn atProjection(self: *const Parser) bool {
        return self.atContextualMember(token.contextual_words.projection);
    }

    fn atDelegation(self: *const Parser) bool {
        return self.cursor.at(.identifier) and std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), token.contextual_words.delegation);
    }

    fn parseDelegationTarget(self: *Parser) !TokenId {
        const next_declaration = self.cursor.precededByNewline() and
            (self.atDeclaration() or self.atAssociatedType() or self.atProjection() or self.atTraversal());
        if (!next_declaration) {
            if (self.cursor.eat(.identifier)) |field| return field;
        }
        try self.reportAt(.s_name, self.cursor.current(), "expected a stored field after `via`", "delegation names one direct field");
        return .none;
    }

    /// Whether a member begins with `trav`.
    ///
    /// Contextual for the reason `proj` is, and read by the same routine: the
    /// word followed by the name it introduces.
    fn atTraversal(self: *const Parser) bool {
        return self.atContextualMember(token.contextual_words.traversal);
    }

    /// A contextual word standing where a member begins, followed by the name
    /// that member declares.
    ///
    /// One reader, because a word is a keyword here only by its position and
    /// two readings of "here" would put one word in a position the other did
    /// not -- which the recovery loops, asking the same question a second time,
    /// are exactly where it would show.
    fn atContextualMember(self: *const Parser, word: []const u8) bool {
        if (!self.cursor.at(.identifier)) return false;
        if (!std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), word)) return false;
        return self.cursor.peekAt(1) == .identifier;
    }

    /// Whether `default` begins a default implementation here.
    ///
    /// `default` is a contextual word: before `impl` it marks a fallback
    /// implementation, and anywhere else it is a name, which is what lets a
    /// trait declare `fn default() -> Self`.
    fn atDefaultImplementation(self: *const Parser) bool {
        if (!self.cursor.at(.identifier)) return false;
        if (!std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), token.contextual_words.default_implementation)) return false;
        return self.cursor.peekAt(1) == .keyword_impl;
    }

    /// Whether `template` begins a structural template here.
    ///
    /// `template` is a contextual word: before `impl` at the start of a
    /// declaration it marks a template, and anywhere else it is a name, so a
    /// parameter, a field or a function may be called `template`.
    fn atTemplateImplementation(self: *const Parser) bool {
        if (!self.cursor.at(.identifier)) return false;
        if (!std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), token.contextual_words.template_implementation)) return false;
        return self.cursor.peekAt(1) == .keyword_impl;
    }

    /// Whether `template` is followed by a name where a declaration begins:
    /// a template whose `impl` is missing or misspelt, since a name followed
    /// by another name starts no other declaration.
    /// The name must sit on the line `template` does: a stray `template`
    /// line is not read into the declaration below it.
    fn atTemplateMissingImpl(self: *const Parser) bool {
        if (!self.cursor.at(.identifier)) return false;
        if (!std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), token.contextual_words.template_implementation)) return false;
        return self.cursor.peekAt(1) == .identifier and self.nextOnThisLine(1);
    }

    /// Whether the token `n` significant tokens ahead sits on the line the
    /// current token does. Reads the gap between consecutive tokens only.
    fn nextOnThisLine(self: *const Parser, n: u32) bool {
        var from = self.cursor.current();
        var k: u32 = 1;
        while (k <= n) : (k += 1) {
            const to = self.cursor.ahead(k) orelse return false;
            const gap = self.cursor.source[self.cursor.spanAt(from).end..self.cursor.spanAt(to).start];
            if (std.mem.indexOfScalar(u8, gap, '\n') != null) return false;
            from = to;
        }
        return true;
    }

    /// Which braces a declared type is being read in, and so what it may say.
    const TypeMember = enum {
        /// A trait's. The type is asked for here and settled elsewhere.
        asked,
        /// An implementation of a trait's. The type is settled here.
        answered,
    };

    /// `type Item` in a trait, and `type Item = UInt8` in an implementation of
    /// it.
    ///
    /// One routine for both sides, because a member is what a trait declares
    /// and what an implementation supplies. Reading them apart would be two
    /// grammars for one form, and the two would come to disagree about what it
    /// is -- so the side is a parameter and the difference is one report.
    fn parseAssociatedType(self: *Parser, side: TypeMember) std.mem.Allocator.Error!node.DeclId {
        const start = self.cursor.advance();

        // The name is what said this was a member at all, so there is one to
        // take: a lone `type` is a name written where no member can begin, and
        // the braces this sits in report it as that.
        const name = self.cursor.advance();

        const at_colon = self.cursor.current();
        const bounds = try self.parseBounds();

        var settled: node.TypeRef = .{ .name = .none };
        const at_equal = self.cursor.current();
        if (self.cursor.eat(.equal) != null) settled = try self.parseWrittenType();

        // Read and then refused, rather than left unparsed: what follows the
        // `=` is a written type wherever it is, and a reader that stopped here
        // would report the rest of it as a second mistake.
        if (side == .asked and settled.wasWritten()) {
            try self.reportAt(
                .s_entry,
                at_equal,
                "a trait declares a type and does not settle it",
                "an implementation says what it is",
            );
        }

        // The mirror of the refusal above. What a settling must satisfy is
        // the trait's to say, so a bound written on the answering side would
        // be a requirement the implementation wrote for itself: nothing reads
        // it, and nothing outside could rely on it.
        if (side == .answered and bounds.len() != 0) {
            try self.reportAt(
                .s_entry,
                at_colon,
                "a settled type carries no bound",
                "the trait that declares it says what it requires",
            );
        }

        try self.endBodilessDecl("this declared type ends here");

        return self.builder.addDecl(.{
            .tag = .associated_type,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = .{ .start = 0, .end = 0 },
            .bounds = bounds,
            .returns = settled,
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    fn traitDecl(
        self: *Parser,
        start: TokenId,
        name: TokenId,
        type_params: node.TypeParamRange,
        bounds: node.BoundRange,
        where_at: TokenId,
        where_predicates: node.WherePredicateRange,
    ) std.mem.Allocator.Error!node.DeclId {
        return self.builder.addDecl(.{
            .tag = .trait_,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .type_params = type_params,
            .bounds = bounds,
            .where_at = where_at,
            .where_predicates = where_predicates,
            .params = .{ .start = 0, .end = 0 },
            .returns = .{ .name = .none },
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    fn implDecl(
        self: *Parser,
        tag: node.Decl.Tag,
        start: TokenId,
        head: node.TypeRef,
        trait_ref: node.TraitRef,
        type_params: node.TypeParamRange,
        where_at: TokenId,
        where_predicates: node.WherePredicateRange,
        template_requirements: node.TemplateRequirementRange,
    ) std.mem.Allocator.Error!node.DeclId {
        // A callable or an array head is kept whole as the one argument of its
        // declaration: a signature lives in the callable-type table and a
        // length is an expression, which a declaration's own columns have no
        // field for.
        var head_args = head.args;
        if (head.kind == .callable or head.kind == .array) {
            const first = self.builder.typeRefMark();
            try self.builder.addTypeRef(head);
            head_args = .{ .start = first, .end = first + 1 };
        }
        return self.builder.addDecl(.{
            .tag = tag,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = head.at,
            .head_args = head_args,
            .head_kind = head.kind,
            .type_params = type_params,
            .trait_ref = trait_ref,
            .where_at = where_at,
            .where_predicates = where_predicates,
            .template_requirements = template_requirements,
            .params = .{ .start = 0, .end = 0 },
            .returns = .{ .name = .none },
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    /// Whether the cursor sits where a declaration can begin. One place, so
    /// recovery and dispatch cannot disagree about what a declaration is.
    fn atDeclaration(self: *const Parser) bool {
        if (self.atDefaultImplementation() or self.atTemplateImplementation() or self.atBenchmark()) return true;
        return switch (self.cursor.peek()) {
            .keyword_pub,
            .keyword_internal,
            .keyword_export,
            .at_sign,
            .keyword_opaque,
            .keyword_linear,
            .keyword_copyable,
            .keyword_carrier,
            .keyword_unshareable,
            .keyword_shareable,
            .keyword_test,
            .keyword_derive,
            .keyword_impl,
            .keyword_fn,
            .keyword_extern,
            .keyword_trait,
            .keyword_import,
            .keyword_use,
            .keyword_enum,
            .keyword_struct,
            .keyword_let,
            => true,
            // `type` and `alias` are not keywords, so recovery asks the same
            // question dispatch does rather than falling through to a token
            // switch that cannot see them.
            else => self.atNewtype() or self.atAlias(),
        };
    }

    /// A dotted path, and the element its name comes from.
    ///
    /// One routine, because `import` and `use` write the same thing and had
    /// come to read it two ways. A path element is a name and a name can end a
    /// statement, so the newline after one ends the declaration rather than
    /// reaching down a line for another element -- and left out of the `use`
    /// loop, a re-export swallowed the line below it and exported whatever it
    /// found there.
    ///
    /// The range ends at the last element rather than at whatever the cursor
    /// reached. The cursor skips trivia, so a range taken from it runs to the
    /// next declaration and swallows the comments between -- which the
    /// formatter then had to undo by re-scanning the tokens for the tight end.
    const Path = struct { range: TokenRange, last: TokenId };

    fn parsePath(self: *Parser, comptime what: []const u8, comptime missing: []const u8) !Path {
        const path_start = self.cursor.current();
        var last = self.cursor.current();
        if (self.cursor.eat(.identifier)) |first| {
            last = first;
            while (!self.regionEndsAtALineBreak() and self.cursor.eat(.dot) != null) {
                const seg = self.cursor.current();
                if (self.cursor.eat(.identifier) == null) {
                    try self.reportAt(.s_name, seg, "expected a name after `.`", "a path element is a name");
                    break;
                }
                last = seg;
            }
        } else {
            try self.reportAt(.s_name, path_start, "expected a path after `" ++ what ++ "`", missing);
        }
        return .{
            .range = .{ .start = path_start, .end = TokenId.at(last.index() + 1) },
            .last = last,
        };
    }

    /// `import a.b;`, or `import a.b as c;`.
    ///
    /// The dots separate directories, not namespaces: `util.hash` names the
    /// directory `util/hash` beside the importing module and loads nothing
    /// called `util`. What the import binds is the last element, or the alias
    /// where one is given.
    fn parseImport(self: *Parser) !node.DeclId {
        const start = self.cursor.current();
        _ = self.cursor.advance(); // import

        const parsed = try self.parsePath("import", "an import names a directory");
        const path = parsed.range;

        // The alias replaces the last element as the name this file uses, which
        // is the only way two paths ending in the same element can both be
        // imported here.
        var name = parsed.last;
        if (!self.finishedAtALineBreak() and self.cursor.eat(.keyword_as) != null) {
            const alias = try self.expectName(.s_name, "expected a name after `as`", "an alias is a name");
            if (alias != .none) {
                name = alias;
            }
        }

        // An import ends where a statement does: at a `;`, at the newline
        // after it, or at the end of the file. It is a declaration rather than
        // a statement, but nothing about that makes a different terminator
        // worth learning.
        const separated = self.cursor.eat(.semicolon) != null;
        if (!separated) {
            if (!self.cursor.precededByNewline() and !self.cursor.atEnd()) {
                try self.reportAt(
                    .s_separator,
                    self.cursor.current(),
                    "expected `;` or a newline",
                    "this import ends here",
                );
            }
            try self.noteContinuation();
        }

        return self.builder.addDecl(.{
            .tag = .import_,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = .{ .start = 0, .end = 0 },
            .returns = .{ .name = .none },
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
            .path = path,
        });
    }

    /// `pub use m.Name;`.
    ///
    /// The last element is a declaration in the module the rest names, which
    /// is what makes this different from an import: an import binds a module
    /// and this binds something inside one. What it binds it under is that
    /// last element, so a re-export cannot rename what it re-exports.
    fn parseUse(self: *Parser) !node.DeclId {
        const start = self.cursor.current();
        _ = self.cursor.advance(); // use

        const parsed = try self.parsePath("use", "a re-export names a declaration");
        const path = parsed.range;
        const last = parsed.last;

        // A re-export ends where an import does, and for the same reason: a
        // newline ends a statement, and a declaration is not worth a second
        // terminator to learn.
        const separated = self.cursor.eat(.semicolon) != null;
        if (!separated) {
            if (!self.cursor.precededByNewline() and !self.cursor.atEnd()) {
                try self.reportAt(
                    .s_separator,
                    self.cursor.current(),
                    "expected `;` or a newline",
                    "this re-export ends here",
                );
            }
            try self.noteContinuation();
        }

        return self.builder.addDecl(.{
            .tag = .use_,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = last,
            .params = .{ .start = 0, .end = 0 },
            .returns = .{ .name = .none },
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
            .path = path,
        });
    }

    /// `enum Name { A, B }`. Declares a type rather than a value, so it has no
    /// parameters, no return type and no body.
    fn parseEnum(self: *Parser, attached: node.DeriveTraitRange) !node.DeclId {
        const first_derive = self.builder.deriveTraitMark();
        const start = self.cursor.current();
        _ = self.cursor.advance(); // enum

        const name = self.cursor.current();
        _ = try self.expectName(.s_name, "expected a name after `enum`", "an enum needs a name");
        const type_params = try self.parseTypeParams(.admitted);

        var where_at = TokenId.none;
        var where_predicates = node.WherePredicateRange.empty;
        if (self.cursor.eat(.keyword_where)) |at| {
            where_at = at;
            where_predicates = try self.parseWherePredicates();
        }

        const first = self.builder.variantMark();
        if (self.cursor.eat(.l_brace) == null) {
            try self.reportAt(.s_enum, self.cursor.current(), "expected `{`", "an enum lists its variants");
        } else {
            while (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
                const before = self.cursor.current();

                const annotation_start: u32 = @intCast(self.builder.annotations.items.len);
                while (self.cursor.at(.at_sign) and self.cursor.peekAt(1) == .identifier) {
                    try self.parseSiteAnnotation();
                }
                const annotation_end: u32 = @intCast(self.builder.annotations.items.len);
                const annotations: node.AnnotationRange = if (annotation_start == annotation_end) .empty else .{ .start = annotation_start, .end = annotation_end };
                if (try self.stepOverTypeIntruders(.s_enum, "an enum lists its variants, and `impl Name { .. }` holds what it can do")) continue;
                if (self.cursor.at(.r_brace)) break;

                // A keyword taken in a variant's name declares no variant, so
                // its payload is read and nothing asks for the variant again.
                const vname = try self.expectName(.s_enum, "expected a variant name", "a variant is a name");
                if (vname != .none) {
                    const fields = try self.parsePayload();
                    if (self.cursor.tags[vname.index()] == .identifier) try self.builder.addVariant(.{ .name = vname, .fields = fields, .annotations = annotations });
                }

                // A trailing comma is allowed: a variant list is edited a line
                // at a time, and the last line should not be special.
                if (self.cursor.eat(.comma) == null) break;

                // Recovery that consumes nothing would loop forever, the same
                // way a statement sequence would.
                if (self.cursor.current() == before) _ = self.cursor.advance();
            }

            if (self.cursor.eat(.r_brace) == null) {
                try self.reportAt(.s_enum, self.cursor.current(), "expected `}`", "this enum is never closed");
            }
        }

        return self.builder.addDecl(.{
            .tag = .enum_,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = .{ .start = 0, .end = 0 },
            .type_params = type_params,
            .where_at = where_at,
            .where_predicates = where_predicates,
            .returns = .{ .name = .none },
            .body = .none,
            .variants = .{ .start = first, .end = self.builder.variantMark() },
            .derive_traits = if (first_derive == self.builder.deriveTraitMark()) attached else .{ .start = if (attached.len() == 0) first_derive else attached.start, .end = self.builder.deriveTraitMark() },
        });
    }

    /// What a variant carries, as a run of fields.
    ///
    /// Spelled like a call because a variant is constructed like one, and a
    /// grammar that declares an alternative one way and builds it another
    /// makes a reader learn two shapes for one thing.
    fn parsePayload(self: *Parser) !node.FieldRange {
        const start = self.builder.fieldMark();
        if (self.cursor.eat(.l_paren) == null) return .{ .start = start, .end = start };

        while (!self.cursor.atEnd() and !self.cursor.at(.r_paren)) {
            const before = self.cursor.current();

            var payload_marker: TokenId = .none;
            var marker_namespace: TokenId = .none;
            if (self.cursor.eat(.at_sign) != null) {
                payload_marker = try self.expectName(.s_enum, "expected a payload annotation", "name an annotation declared for a payload");
                if (self.cursor.eat(.dot) != null) {
                    marker_namespace = payload_marker;
                    payload_marker = try self.expectName(.s_enum, "expected a payload annotation", "name the annotation after its module");
                }
            }
            const ty = self.cursor.current();
            if (self.startsWrittenType()) {
                // Positional, so no name -- what a variant carries is reached
                // by matching rather than by naming.
                const written = try self.parseWrittenType();
                try self.builder.addField(.{
                    .written = written,
                    .type_end = self.justPassed(),
                    .payload_marker = payload_marker,
                    .marker_namespace = marker_namespace,
                });
                if (payload_marker != .none) {
                    const arg = self.builder.typeRefMark();
                    try self.builder.addTypeRef(written);
                    try self.builder.addDeriveTrait(.{
                        .ref = .{ .name = payload_marker, .args = .{ .start = arg, .end = self.builder.typeRefMark() } },
                        .tokens = self.rangeFrom(payload_marker),
                        .payload_marker = true,
                    });
                }
            } else {
                try self.reportAt(.s_type, ty, "expected a type", "a variant carries values of some type");
            }

            if (self.cursor.eat(.comma) == null) break;
            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        if (self.cursor.eat(.r_paren) == null) {
            try self.reportAt(.s_enum, self.cursor.current(), "expected `)`", "this payload is never closed");
        }
        return .{ .start = start, .end = self.builder.fieldMark() };
    }

    /// `struct Name { x: T, y: U }`.
    ///
    /// Declares a type as named parts. Like an enum it has no body and no
    /// parameters, and unlike one its parts are named: a field is reached by
    /// naming it, so the name is what a reader writes rather than a position
    /// they count.
    fn parseStruct(self: *Parser) !node.DeclId {
        const start = self.cursor.current();
        _ = self.cursor.advance(); // struct

        const name = self.cursor.current();
        _ = try self.expectName(.s_name, "expected a name after `struct`", "a struct needs a name");
        const type_params = try self.parseTypeParams(.admitted);

        var where_at = TokenId.none;
        var where_predicates = node.WherePredicateRange.empty;
        if (self.cursor.eat(.keyword_where)) |at| {
            where_at = at;
            where_predicates = try self.parseWherePredicates();
        }

        const first = self.builder.fieldMark();
        if (self.cursor.eat(.l_brace) == null) {
            try self.reportAt(.s_struct, self.cursor.current(), "expected `{`", "a struct lists its fields");
        } else {
            while (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
                const before = self.cursor.current();

                const annotation_start: u32 = @intCast(self.builder.annotations.items.len);
                while (self.atSiteAnnotation()) try self.parseSiteAnnotation();
                const annotation_end: u32 = @intCast(self.builder.annotations.items.len);
                if (try self.stepOverTypeIntruders(.s_struct, "a struct holds its fields, and `impl Name { .. }` holds what it can do")) continue;
                if (self.cursor.at(.r_brace)) break;

                const fname = if (self.cursor.at(.int_literal) and self.cursor.textOf(self.cursor.current()).len == 1)
                    self.cursor.advance()
                else
                    try self.expectName(.s_field, "expected a field name", "a field is a name and a type");
                if (fname == .none) {} else if (self.cursor.eat(.colon) == null) {
                    try self.reportAt(.s_field, self.cursor.current(), "expected `:`", "a field is always annotated");
                } else {
                    const ty = self.cursor.current();
                    if (self.startsWrittenType()) {
                        const written = try self.parseWrittenType();
                        const type_end = self.justPassed();
                        const default_value = if (self.cursor.eat(.equal) != null) try self.parseFull() else ExprId.none;
                        // A keyword taken in the field's name declares no
                        // field, so no literal is asked to give it a value.
                        if (isFieldName(self.cursor.tags[fname.index()])) try self.builder.addField(.{
                            .name = fname,
                            .written = written,
                            .type_end = type_end,
                            .annotations = if (annotation_start == annotation_end) .empty else .{ .start = annotation_start, .end = annotation_end },
                            .default_value = default_value,
                        });
                    } else {
                        try self.reportAt(.s_type, ty, "expected a type", "a `:` introduces a type");
                    }
                }

                // A trailing comma is allowed: a field list is edited a line
                // at a time, and the last line should not be special.
                if (self.cursor.eat(.comma) == null) break;

                // Recovery that consumes nothing would loop forever.
                if (self.cursor.current() == before) _ = self.cursor.advance();
            }

            if (self.cursor.eat(.r_brace) == null) {
                try self.reportAt(.s_struct, self.cursor.current(), "expected `}`", "this struct is never closed");
            }
        }

        return self.builder.addDecl(.{
            .tag = .struct_,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = .{ .start = 0, .end = 0 },
            .type_params = type_params,
            .where_at = where_at,
            .where_predicates = where_predicates,
            .returns = .{ .name = .none },
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
            .fields = .{ .start = first, .end = self.builder.fieldMark() },
        });
    }

    /// Whether a module-level declaration begins with `type`.
    ///
    /// `type` is not in the keyword table, exactly as it is not before a
    /// trait's or an implementation's declared type: a module-level
    /// declaration begins with `fn`, `extern`, `trait`, `import`, `use`,
    /// `enum`, `struct`, `let` or `impl`, and with nothing else, so position
    /// alone tells `type Name = Base` from an ordinary name written where no
    /// declaration can begin. The same reading `atAssociatedType` gives at a
    /// different position in the grammar, so the two forms cannot collide:
    /// one is read only inside a trait's or an implementation's braces, and
    /// this one only at the top of a file.
    fn atNewtype(self: *const Parser) bool {
        if (!self.cursor.at(.identifier)) return false;
        const word = token.contextual_words.declared_type;
        if (!std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), word)) return false;
        return self.cursor.peekAt(1) == .identifier;
    }

    /// `type Name = Base`, `type Name[T] = Base` and `type Name = Base where
    /// it in lo..=hi`.
    ///
    /// A distinct nominal type over one base: same representation, a
    /// different contract. No braces, because nothing new is represented --
    /// a type's braces hold its representation and nothing else, and this
    /// declares none of its own.
    fn parseNewtype(self: *Parser) std.mem.Allocator.Error!node.DeclId {
        const start = self.cursor.current();
        _ = self.cursor.advance(); // type

        // `atNewtype` already confirmed an identifier sits here.
        const name = self.cursor.advance();
        const type_params = try self.parseTypeParams(.admitted);

        if (self.cursor.eat(.equal) == null) {
            try self.reportAt(.s_equals, self.cursor.current(), "expected `=`", "a newtype is declared over a base type");
        }

        const base = try self.parseWrittenType();

        var refinement: ?node.Refinement = null;
        // A reserved word cannot begin a statement, so seeing `where` here --
        // on this line or, past a line break, on the next -- can only be this
        // clause continuing the head. No lookahead past the break is needed:
        // the token itself already decides it.
        if (self.cursor.at(.keyword_where)) refinement = try self.parseRefinement();

        try self.endBodilessDecl("this declaration ends here");

        return self.builder.addDecl(.{
            .tag = .newtype,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = .{ .start = 0, .end = 0 },
            .type_params = type_params,
            .returns = base,
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
            .has_refinement = refinement != null,
            .refinement_at = if (refinement) |r| r.at else .none,
            .refinement_lo_minus = if (refinement) |r| r.lo_minus else .none,
            .refinement_lo = if (refinement) |r| r.lo_token else .none,
            .refinement_hi_minus = if (refinement) |r| r.hi_minus else .none,
            .refinement_hi = if (refinement) |r| r.hi_token else .none,
            .refinement_inclusive = if (refinement) |r| r.inclusive else false,
        });
    }

    /// Whether the cursor stands at `alias Name`: the contextual word, then a
    /// name. Read by position exactly as `type Name` is, because a module-level
    /// declaration begins with a keyword and nothing else.
    fn atAlias(self: *const Parser) bool {
        if (!self.cursor.at(.identifier)) return false;
        const word = token.contextual_words.type_alias;
        if (!std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), word)) return false;
        return self.cursor.peekAt(1) == .identifier;
    }

    /// `alias Name = Type`, and `alias Name[T] = Type`.
    ///
    /// Another name for a written type. It declares no representation, so
    /// it takes no braces and no refinement: a clause narrowing what a type
    /// admits makes a new type, which is what `type` declares.
    fn parseAlias(self: *Parser) std.mem.Allocator.Error!node.DeclId {
        const start = self.cursor.current();
        _ = self.cursor.advance(); // alias

        // `atAlias` already confirmed an identifier sits here.
        const name = self.cursor.advance();
        const type_params = try self.parseTypeParams(.admitted);

        if (self.cursor.eat(.equal) == null) {
            try self.reportAt(.s_equals, self.cursor.current(), "expected `=`", "an alias names the type written after `=`");
        }

        const named = try self.parseWrittenType();

        try self.endBodilessDecl("this alias ends here");

        return self.builder.addDecl(.{
            .tag = .alias,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = .{ .start = 0, .end = 0 },
            .returns = named,
            .body = .none,
            .variants = .{ .start = 0, .end = 0 },
            .type_params = type_params,
        });
    }

    /// `where it in lo..=hi`, called with the cursor already at `where`.
    ///
    /// A malformed clause reports through the shapes a written type and a
    /// range already report through -- [S-Type] for a missing structural
    /// word, [S-Range] for a bound that is not a literal -- rather than a
    /// rule of its own: nothing about a refinement's grammar is new, it is a
    /// range with a name in front.
    ///
    /// The one line break the clause admits is the one before `where`,
    /// already spent by the caller before this is reached: `parseNewtype`
    /// commits to the clause on the token alone, not on whether a break came
    /// first. The rest of the clause is the line `where` opens, and it is
    /// read from a cursor that ends where that line does -- so a break past
    /// `where` ends the declaration wherever it falls, at one of these
    /// positions, inside a bound, or at a position a later clause form adds,
    /// through the one rule rather than through a check written at each. A
    /// clause a break cut short is a clause nobody wrote: what it holds is
    /// recorded as missing rather than as the range the tokens before the
    /// break would make.
    fn parseRefinement(self: *Parser) std.mem.Allocator.Error!node.Refinement {
        const at = self.cursor.advance(); // where

        const nothing: node.Refinement = .{
            .at = at,
            .lo_minus = .none,
            .lo_token = .none,
            .hi_minus = .none,
            .hi_token = .none,
            .inclusive = false,
        };
        var out = nothing;

        const line_end = self.cursor.lineEnd();
        const whole = self.cursor.narrowTo(line_end);
        self.clause = .{ .end = line_end };
        defer {
            self.cursor.widen(whole);
            self.clause = null;
        }

        const it = self.cursor.current();
        if (self.cursor.at(.identifier) and std.mem.eql(u8, self.cursor.textOf(it), "it")) {
            _ = self.cursor.advance();
        } else {
            try self.reportAt(.s_type, it, "expected `it`", "a refinement names its value `it`");
        }

        if (self.cursor.eat(.keyword_in) == null) {
            try self.reportAt(
                .s_type,
                self.cursor.current(),
                "expected `in`",
                "a refinement states the range its value lies in",
            );
        }

        const lo = try self.parseBound();
        out.lo_minus = lo.minus;
        out.lo_token = lo.digits;

        if (isRangeOp(self.cursor.peek())) {
            out.inclusive = self.cursor.peek() == .dot_dot_equal;
            _ = self.cursor.advance();
        } else {
            try self.reportAt(.s_range, self.cursor.current(), "expected `..` or `..=`", "a refinement is a range");
        }

        const hi = try self.parseBound();
        out.hi_minus = hi.minus;
        out.hi_token = hi.digits;

        if (self.clause.?.reported) return nothing;
        return out;
    }

    /// A bound: an integer literal, and the `-` that may precede it.
    ///
    /// One routine, because a bound is one thing written in two places. Read
    /// separately, a range pattern's took its sign and a refinement clause's
    /// did not -- so `-40..=40` was an ordinary pattern and a clause the
    /// parser could not read at all, which then folded to an empty range over
    /// a base whose values are mostly negative.
    ///
    /// The digits are `.none` where none were written, which is what the
    /// caller records for a clause it could not fully read.
    fn parseBound(self: *Parser) std.mem.Allocator.Error!node.Bound {
        const minus = if (self.cursor.at(.minus)) self.cursor.advance() else TokenId.none;

        const digits = self.cursor.current();
        if (self.cursor.eat(.int_literal) == null) {
            try self.reportAt(
                .s_range,
                digits,
                if (minus == TokenId.none) "expected a number" else "expected a number after `-`",
                "a bound is a literal, and a `-` before it negates one",
            );
            return .{ .minus = minus, .digits = TokenId.none };
        }

        return .{ .minus = minus, .digits = digits };
    }

    /// A module or implementation binds a constant, with an optional type.
    /// Its initializer determines the type when no annotation is written.
    fn parseConstant(self: *Parser) std.mem.Allocator.Error!node.DeclId {
        const start = self.cursor.current();
        _ = self.cursor.advance(); // let

        const name = self.cursor.current();
        _ = try self.expectName(.s_name, "expected a name after `let`", "a constant is bound to a name");

        var written: node.TypeRef = .{ .name = .none };
        if (self.cursor.eat(.colon) != null) {
            written = try self.parseWrittenType();
        }

        if (self.cursor.eat(.equal) == null) {
            try self.reportAt(.s_equals, self.cursor.current(), "expected `=`", "a constant is given a value");
        }
        const init_expr = try self.parseInitializer();

        // A constant is a binding, so it ends where one does. One routine for
        // both, or a `;` written here would answer a rule stated somewhere
        // else.
        try self.endBinding(init_expr);

        return self.builder.addDecl(.{
            .tag = .constant,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = .{ .start = 0, .end = 0 },
            .returns = written,
            .body = .none,
            .init = init_expr,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    /// `trav positions = 0..4`, in a type's own implementation.
    ///
    /// Its optional read receiver supplies the walked value to the positions
    /// expression. The iterator type is inferred from that expression.
    fn parseTraversal(self: *Parser) std.mem.Allocator.Error!node.DeclId {
        const start = self.cursor.advance();

        // The name is what said this was a member at all, so there is one to
        // take: a lone `trav` is a name written where no member can begin, and
        // the braces this sits in report it as that.
        const name = self.cursor.advance();
        const params = if (self.cursor.at(.l_paren)) try self.parseParams(.declaration) else node.ParamRange{ .start = 0, .end = 0 };
        try self.refuseParameterPatterns(params, "a traversal's parameter is a name", "a traversal's receiver is the value it walks");

        if (self.atDelegation()) {
            const via = self.cursor.advance();
            const target = try self.parseDelegationTarget();
            if (params.start != params.end) try self.reportAt(.s_entry, via, "a forwarded traversal declares no receiver", "the array supplies fixed positions without a receiver");
            try self.endBodilessDecl("a forwarded traversal ends after its field");
            return self.builder.addDecl(.{
                .tag = .traversal_,
                .main_token = start,
                .token_range = self.rangeFrom(start),
                .name = name,
                .params = params,
                .returns = .{ .name = .none },
                .body = .none,
                .variants = .{ .start = 0, .end = 0 },
                .delegation = .{ .via = via, .target = target },
            });
        }

        if (self.cursor.eat(.equal) == null) {
            try self.reportAt(.s_equals, self.cursor.current(), "expected `=`", "a traversal is given the positions it runs through");
        }
        const init_expr = try self.parseFull();

        // A traversal binds a name to an expression, so it ends where a
        // binding does. One routine for both, or a `;` written here would
        // answer a rule stated somewhere else.
        try self.endBinding(init_expr);

        return self.builder.addDecl(.{
            .tag = .traversal_,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = params,
            .returns = .{ .name = .none },
            .body = .none,
            .init = init_expr,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    /// `fn name(params) -> Type { body }`, or `fn name(params) { body }` for
    /// one that returns nothing. A function with a body, which is every one outside a trait.
    fn parseFunction(self: *Parser, site: Site) !node.DeclId {
        return self.parseCallable(.required, .function, site, null);
    }

    /// A signature: the same header, ended by a newline rather than a body.
    /// The one declaration form that carries no code.
    fn parseSignature(self: *Parser, result_end: *TokenId) !node.DeclId {
        return self.parseCallable(.signature, .function, .member, result_end);
    }

    /// An `extern fn`, which names a symbol and declares no body.
    fn parseExtern(self: *Parser) !node.DeclId {
        // Past `extern`, so that what follows is the `fn` every other callable
        // starts at and one reader of a signature serves all three.
        _ = self.cursor.advance();
        return self.parseCallable(.external, .function, .member, null);
    }

    /// `proj at(inout self: Self, i: I) -> Elem`, with a body where an
    /// implementation writes one and without where a trait declares one.
    ///
    /// The same header a function writes, read by the same routine: what a
    /// projection differs in is what its braces mean, and that is settled where
    /// the body is judged rather than where it is read.
    fn parseProjection(self: *Parser, body_rule: Body) !node.DeclId {
        return self.parseCallable(body_rule, .projection, .member, null);
    }

    /// What a callable does about a body.
    ///
    /// Three answers rather than a flag, because the third is not the second:
    /// a trait's signature is never called, and an `extern` is called and
    /// defined somewhere this compiler did not compile.
    const Body = enum { required, signature, external };

    /// Where a callable is declared, which decides what a refused `-> ()`
    /// should become: a top-level `main` may be the entry point, which
    /// answers its exit status.
    const Site = enum { member, top_level };

    /// Which member form is being read, which decides the word it begins with
    /// and the tag it is recorded under. Not what it does about a body: a
    /// projection is declared without one and supplied with one, exactly as a
    /// function is.
    const Callable = enum {
        function,
        projection,

        fn wantsAName(self: Callable) []const u8 {
            return switch (self) {
                .function => "expected a name after `fn`",
                .projection => "expected a name after `proj`",
            };
        }

        fn needsAName(self: Callable) []const u8 {
            return switch (self) {
                .function => "a function needs a name",
                .projection => "a projection needs a name",
            };
        }

        fn needsABody(self: Callable) []const u8 {
            return switch (self) {
                .function => "a function needs a body",
                .projection => "a projection needs a body",
            };
        }
    };

    /// `-> ()` after a callable's parameters, refused by [S-UnitResult]: a
    /// callable that returns nothing writes no result type, so `()` there is
    /// a second spelling of the omitted one. Consumes the `()` and answers
    /// whether it was there, leaving the result unwritten either way.
    ///
    /// Only the unit type written whole. `-> ((), ())` and
    /// `-> Result[(), E]` are results that hold a unit, not unit itself.
    fn refuseWrittenUnit(self: *Parser, arrow: TokenId, label: []const u8, help: []const u8, before_where: ?[]const u8) !bool {
        // `()` inside any number of grouping parentheses, `(())` included:
        // every `(` before the first `)`, then as many `)`. Read once
        // through a copy of the cursor, which becomes the cursor only when
        // the whole shape is there.
        var probe = self.cursor;
        var opens: u32 = 0;
        while (probe.at(.l_paren)) : (opens += 1) _ = probe.advance();
        if (opens == 0) return false;
        var close = probe.current();
        for (0..opens) |_| {
            if (!probe.at(.r_paren)) return false;
            close = probe.advance();
        }
        // A lambda writing contracts keeps its arrow before `where`.
        const said = if (before_where != null and probe.at(.keyword_where)) before_where.? else help;
        self.cursor = probe;
        const labels = try self.sink.arena.alloc(Label, 1);
        labels[0] = .{
            .file = self.file,
            .span = Span.merge(self.cursor.spanAt(arrow), self.cursor.spanAt(close)),
            .message = label,
            .style = .primary,
        };
        try self.sink.add(.{
            .severity = .err,
            .code = .s_unit_result,
            .message = "a function that returns nothing writes no result type",
            .labels = labels,
            .notes = try self.sink.arena.dupe([]const u8, &.{said}),
        });
        return true;
    }

    test "a written unit result is refused wherever a result is written, and nothing holding a unit is" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        const refused = [_][]const u8{
            "fn f() -> () {}\n",
            "fn f() -> () where carries() {}\n",
            "fn f() -> (()) {}\n",
            "trait T { fn f(self: Self) -> () }\n",
            "extern fn f(at: UInt64) -> ()\n",
            "fn f(_g: fn(x: UInt8) -> ()) {}\n",
            "fn f() { let _g = |x: UInt8| -> () { x } }\n",
            "test \"f\" -> () {}\n",
        };
        for (refused) |text| {
            try testing.expectEqualSlices(?Code, &.{.s_unit_result}, try codesOf(gpa, text));
        }

        const accepted = [_][]const u8{
            "fn f() {}\n",
            "fn f() where carries() {}\n",
            "trait T { fn f(self: Self) }\n",
            "extern fn f(at: UInt64)\n",
            "fn f(_g: fn(x: UInt8), _h: inout fn(inout x: UInt8) where carries()) {}\n",
            "fn f() -> ((), ()) { ((), ()) }\n",
            "fn f() -> Result[(), UInt8] { .Ok(()) }\n",
            "fn f() { let _g = |x: UInt8| -> where carries() { x } }\n",
        };
        for (accepted) |text| {
            try testing.expectEqualSlices(?Code, &.{}, try codesOf(gpa, text));
        }

        // A lambda writing contracts keeps its arrow, so only `()` goes,
        // however many parentheses group it.
        for ([_][]const u8{ "()", "(())" }) |unit| {
            const text = try std.fmt.allocPrint(gpa, "fn f() {{ let _g = |x: UInt8| -> {s} where carries() {{ x }} }}\n", .{unit});
            const source: Source = .{ .path = "t.lin", .text = text };
            var sink = Sink.init(gpa);
            var interner: Interner = .empty;
            const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
            _ = try parse(gpa, &source, .from(0), tokens, &sink);
            try testing.expectEqual(@as(usize, 1), sink.items().len);
            try testing.expectEqualStrings("remove `()`; the `->` stays before `where`", sink.items()[0].notes[0]);
        }
    }

    test "a unit result grouped many times over is refused once" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        const depth = 20_000;
        var text: std.ArrayList(u8) = .empty;
        try text.appendSlice(gpa, "fn f() -> ");
        try text.appendNTimes(gpa, '(', depth);
        try text.appendNTimes(gpa, ')', depth);
        try text.appendSlice(gpa, " {}\n");
        try testing.expectEqualSlices(?Code, &.{.s_unit_result}, try codesOf(gpa, text.items));

        // One `)` too few is no unit, and the parentheses are read as the
        // type they open.
        text.clearRetainingCapacity();
        try text.appendSlice(gpa, "fn f() -> ");
        try text.appendNTimes(gpa, '(', 3);
        try text.appendNTimes(gpa, ')', 2);
        try text.appendSlice(gpa, " {}\n");
        const codes = try codesOf(gpa, text.items);
        try testing.expect(codes.len != 0);
        try testing.expect(codes[0] != .s_unit_result);
    }

    test "a projection still writes the type of the place it names" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        try testing.expectEqualSlices(?Code, &.{.s_type}, try codesOf(arena.allocator(), "trait T { proj at(inout self: Self) }\n"));
    }

    fn parseCallable(self: *Parser, body_rule: Body, kind: Callable, site: Site, result_end: ?*TokenId) !node.DeclId {
        const wants_body = body_rule == .required;
        const start = self.cursor.current();
        _ = self.cursor.advance(); // fn, or proj

        const name = self.cursor.current();
        _ = try self.expectName(.s_name, kind.wantsAName(), kind.needsAName());

        const type_params = try self.parseTypeParams(.admitted);
        const params = try self.parseParams(if (body_rule == .signature and kind == .function) .signature else .declaration);

        var returns: node.TypeRef = .{ .name = .none };
        var return_type: TokenId = .none;
        if (self.cursor.eat(.arrow)) |arrow| {
            return_type = self.cursor.current();
            // A `main` at the top of a file may be the entry point, whose
            // result is its exit status, so the help says both what removing
            // `-> ()` gives and what an entry point writes. Which file is the
            // root is not known here.
            const main = site == .top_level and self.cursor.tags[name.index()] == .identifier and
                std.mem.eql(u8, self.cursor.textOf(name), "main");
            const help = if (main) "remove `-> ()`, or write `-> UInt8` if this `main` is the program's entry point" else remove_written_unit;
            if (kind == .function and try self.refuseWrittenUnit(arrow, omitted_unit_label, help, null)) {
                // Read as the omitted form it should have been, so the rest of
                // the declaration is checked as a function returning `()`. A
                // `main`'s is read as a refused result instead, so an entry
                // point is not refused a second time by [S-Entry].
                if (main) returns = .{ .at = arrow, .name = .none };
            } else if (self.startsWrittenType()) {
                // Which type the name reaches is a question about names, so the
                // parser records what was written and the checker answers it.
                // Through the one reader, `()` included: a second place that
                // knew how to spell a type was a second grammar of them.
                self.result_may_split = true;
                returns = try self.parseWrittenType();
            } else {
                try self.reportAt(.s_type, return_type, "expected a type", "a `->` introduces the return type");
                returns = .{ .at = return_type, .name = .none };
            }
        } else if (kind == .projection) {
            // A function that writes no result returns `()`, and a test
            // answers its default `Result`. A projection names a place, and a
            // place has a type that has to be written.
            try self.reportAt(.s_type, self.cursor.current(), "expected `->`", "a projection declares the type of the place it names");
        }

        if (result_end) |end| {
            if (returns.wasWritten()) end.* = self.cursor.previousToken();
        }

        const where_clause = try self.parseFunctionWhere();
        const contracts = where_clause.contracts;
        const where_at = where_clause.at;
        const where_predicates = where_clause.predicates;

        var body: ExprId = .none;
        var provided = false;
        if (wants_body) {
            if (self.cursor.at(.l_brace)) {
                body = try self.parseBraced("this body is never closed");
            } else {
                try self.reportAt(.s_brace, self.cursor.current(), "expected `{`", kind.needsABody());
            }
        } else if (body_rule == .signature and kind == .function and self.cursor.at(.l_brace)) {
            // A trait's operation written with its body, which every type
            // implementing the trait offers.
            body = try self.parseBraced("this body is never closed");
            provided = true;
        } else if (self.cursor.at(.l_brace)) {
            // A body where none belongs. Read and discarded rather than left
            // for the enclosing loop to trip over: recovery is what lets the
            // declarations after this one still be read.
            if (body_rule == .external) try self.reportAt(
                .s_extern,
                self.cursor.current(),
                "an `extern` has no body",
                "it names a symbol the runtime provides, and declaring one here would define a second",
            ) else try self.reportAt(
                .s_entry,
                self.cursor.current(),
                "a trait's projection has no body",
                "each implementation says which place it names",
            );
            _ = try self.parseBraced("this body is never closed");
        } else {
            try self.endBodilessDecl(
                if (body_rule == .external) "this declaration ends here" else "this signature ends here",
            );
        }

        if (kind == .projection) {
            try self.refuseParameterPatterns(params, "a projection's parameter is a name", "a projection names a place and binds nothing");
        } else if (body == ExprId.none and !wants_body) {
            try self.refuseParameterPatterns(params, "a parameter of a declaration without a body is a name", "a pattern takes an argument apart where a body begins");
        } else {
            try self.refuseUnlabelledPatterns(params);
        }

        return self.builder.addDecl(.{
            .tag = if (wants_body and body == ExprId.none)
                .err
            else switch (kind) {
                .function => .function,
                .projection => .projection,
            },
            .origin = if (body_rule == .external) .external else if (provided) .provided else .written,
            .main_token = start,
            .token_range = self.rangeFrom(start),
            .name = name,
            .params = params,
            .type_params = type_params,
            .where_predicates = where_predicates,
            .where_at = where_at,
            .returns = returns,
            .contracts = contracts,
            .preconditions = where_clause.preconditions,
            .body = body,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    /// A named test or benchmark, after its contextual prefix has been read.
    ///
    /// Recorded as a function, since everything after its name is a
    /// function's: a result, a `where` the checker refuses, a body. Its name
    /// is the string token, so the declaration binds no name, and its main
    /// token is that string, as a function's is the `fn` that opens it.
    ///
    /// Brackets or parentheses after the name are read and refused here: no
    /// call passes a test anything, and nothing settles a type parameter of
    /// one.
    fn parseCase(self: *Parser, is_benchmark: bool) !node.DeclId {
        const name = self.cursor.current();
        try self.readTestName(is_benchmark);

        // Kept on the declaration once refused, so a body naming one still
        // resolves and the refusal is the one report.
        var type_params: node.TypeParamRange = .{ .start = 0, .end = 0 };
        if (self.cursor.at(.l_bracket)) {
            try self.reportAt(.s_test, self.cursor.current(), if (is_benchmark) "a benchmark is not generic" else "a test is not generic", if (is_benchmark) "the compiler writes the only call to a benchmark, so nothing settles this" else "the compiler writes the only call to a test, so nothing settles this");
            type_params = try self.parseTypeParams(.admitted);
        }
        var params: node.ParamRange = .{ .start = 0, .end = 0 };
        if (self.cursor.at(.l_paren)) {
            try self.reportAt(.s_test, self.cursor.current(), if (is_benchmark) "a benchmark takes no parameters" else "a test takes no parameters", if (is_benchmark) "the compiler writes the only call to a benchmark, and has nothing to pass" else "the compiler writes the only call to a test, and has nothing to pass");
            params = try self.parseParams(.declaration);
        }

        var returns: node.TypeRef = .{ .name = .none };
        if (self.cursor.eat(.arrow)) |arrow| {
            const return_type = self.cursor.current();
            if (try self.refuseWrittenUnit(arrow, if (is_benchmark) "a benchmark writing no result answers `Result[bench.Measurement, mem.Oom]`" else "a test writing no result answers `Result[(), testing.Failure]`", remove_written_unit, null)) {
                // Read as the omitted result it should have been.
            } else if (self.startsWrittenType()) {
                self.result_may_split = true;
                returns = try self.parseWrittenType();
            } else {
                try self.reportAt(.s_type, return_type, "expected a type", "a `->` introduces the return type");
                returns = .{ .at = return_type, .name = .none };
            }
        }

        const where_clause = try self.parseFunctionWhere();

        var body: ExprId = .none;
        if (self.cursor.at(.l_brace)) {
            body = try self.parseBraced("this body is never closed");
        } else {
            // At the test, since what follows it is the next declaration.
            try self.reportAt(.s_brace, self.cursor.previousToken(), "expected `{`", if (is_benchmark) "a benchmark needs a body" else "a test needs a body");
        }

        return self.builder.addDecl(.{
            .tag = if (body == ExprId.none) .err else .function,
            .origin = .written,
            .main_token = name,
            .token_range = self.rangeFrom(name),
            .name = name,
            .params = params,
            .type_params = type_params,
            .where_predicates = where_clause.predicates,
            .where_at = where_clause.at,
            .returns = returns,
            .contracts = where_clause.contracts,
            .preconditions = where_clause.preconditions,
            .body = body,
            .variants = .{ .start = 0, .end = 0 },
        });
    }

    /// Look through a visibility prefix without consuming it.
    fn atBenchmarkAfterVisibility(self: *const Parser) bool {
        var after = self.cursor;
        _ = after.advance();
        return benchmarkAt(&after);
    }

    fn atBenchmark(self: *const Parser) bool {
        return benchmarkAt(&self.cursor);
    }

    fn benchmarkAt(cursor: *const Cursor) bool {
        if (!cursor.at(.identifier) or !std.mem.eql(u8, cursor.textOf(cursor.current()), "bench")) return false;
        return switch (cursor.peekAt(1)) {
            .string_literal, .str_open, .string_line => true,
            else => false,
        };
    }

    /// A quoted case name, including malformed strings read before refusal.
    fn atTestName(self: *const Parser) bool {
        return switch (self.cursor.peek()) {
            .string_literal, .str_open, .string_line => true,
            else => false,
        };
    }

    /// Reads a test's name and refuses one that cannot name a test: a string
    /// that interpolates nothing, written on one line, and one `testNameFault`
    /// finds nothing wrong with once decoded.
    fn readTestName(self: *Parser, is_benchmark: bool) !void {
        const at = self.cursor.current();
        switch (self.cursor.peek()) {
            .string_literal => {
                _ = self.cursor.advance();
                var decoded: std.ArrayList(u8) = .empty;
                defer decoded.deinit(self.gpa);
                // An invalid escape was reported by the lexer, and what it
                // decodes to is not a name anything should be judged by.
                if (try text_mod.decode(self.gpa, &decoded, self.cursor.textOf(at)) != null) return;
                const fault = text_mod.testNameFault(decoded.items) orelse return;
                try switch (fault) {
                    .empty => self.reportAt(.s_test, at, if (is_benchmark) "a benchmark's name is not empty" else "a test's name is not empty", if (is_benchmark) "say what the benchmark checks; `linea bench` prints this name and `--filter` matches it" else "say what the test checks; `linea test` prints this name and `--filter` matches it"),
                    .control => self.reportAt(.s_test, at, if (is_benchmark) "a benchmark's name holds no control character" else "a test's name holds no control character", if (is_benchmark) "a name is printed on one line of the report and passed to the benchmark as an argument" else "a name is printed on one line of the report and passed to the test as an argument"),
                    .edge_space => self.reportAt(.s_test, at, if (is_benchmark) "a benchmark's name has no space at either end" else "a test's name has no space at either end", "a space there prints as a name it is not; remove it"),
                };
            },
            .str_open => {
                // The pieces and the expressions between them, up to the
                // piece that closes the literal, which the report spans.
                var depth: usize = 0;
                while (!self.cursor.atEnd()) {
                    const tag = self.cursor.peek();
                    _ = self.cursor.advance();
                    if (tag == .str_open) depth += 1;
                    if (tag == .str_close) {
                        depth -= 1;
                        if (depth == 0) break;
                    }
                }
                try self.sink.addError(.s_test, self.file, self.spanThrough(at), if (is_benchmark) "a benchmark's name interpolates nothing" else "a test's name interpolates nothing", if (is_benchmark) "a benchmark is named where it is written; write the name without `{…}`" else "a test is named where it is written; write the name without `{…}`");
            },
            .string_line => {
                while (self.cursor.at(.string_line)) _ = self.cursor.advance();
                try self.sink.addError(.s_test, self.file, self.spanThrough(at), if (is_benchmark) "a benchmark's name is written on one line" else "a test's name is written on one line", "write the name as one quoted string");
            },
            else => unreachable,
        }
    }

    /// The source from `first` to the end of the token before the cursor.
    fn spanThrough(self: *const Parser, first: TokenId) Span {
        return .{ .start = self.cursor.spanAt(first).start, .end = self.cursor.spanAt(self.cursor.previousToken()).end };
    }

    fn parseContractPath(self: *Parser, is_result: bool) !node.ContractPath {
        const start = self.cursor.current();
        const first: u32 = @intCast(self.builder.contract_steps.items.len);
        const parsed = try self.parseContractProjection(is_result);
        return .{
            .written = .{ .start = start, .end = parsed.end },
            .root = parsed.root,
            .steps = .{ .start = first, .end = @intCast(self.builder.contract_steps.items.len) },
        };
    }

    const ContractProjection = struct { root: TokenId, end: TokenId };

    /// Prefix dereferences follow their operand's postfix fields in the settled
    /// path. Parentheses retain their spelling without creating value expressions.
    fn parseContractProjection(self: *Parser, is_result: bool) std.mem.Allocator.Error!ContractProjection {
        const start = self.cursor.current();
        if (self.atNestingLimit()) {
            try self.refuseToDescend(start, "this contract path nests too deeply");
            return .{ .root = .none, .end = self.cursor.current() };
        }
        self.depth += 1;
        self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;

        if (self.cursor.eat(.star)) |at| {
            const operand = try self.parseContractProjection(is_result);
            try self.builder.contract_steps.append(self.gpa, .{ .dereference = at });
            return operand;
        }
        var parsed: ContractProjection = if (self.cursor.eat(.l_paren) != null) grouped: {
            var inner = try self.parseContractProjection(is_result);
            if (self.cursor.eat(.r_paren)) |close| {
                inner.end = TokenId.at(close.index() + 1);
            } else {
                try self.reportAt(.s_bracket, self.cursor.current(), "expected `)`", "a grouped contract path ends here");
            }
            break :grouped inner;
        } else named: {
            const head = (if (is_result) self.eatFieldName() else self.cursor.eat(.identifier)) orelse {
                try self.reportAt(.s_name, start, "expected a parameter name", "a contract names a parameter or its projections");
                return .{ .root = .none, .end = start };
            };
            break :named .{ .root = head, .end = TokenId.at(head.index() + 1) };
        };
        while (self.cursor.eat(.dot) != null) {
            const at = self.cursor.current();
            const field = self.eatFieldName() orelse {
                try self.reportAt(.s_name, at, "expected a field name", "a contract path names a field after the dot");
                break;
            };
            try self.builder.contract_steps.append(self.gpa, .{ .field = field });
            parsed.end = TokenId.at(field.index() + 1);
        }
        return parsed;
    }

    fn isFieldName(tag: Tag) bool {
        return tag == .identifier or tag == .int_literal;
    }

    fn eatFieldName(self: *Parser) ?TokenId {
        const tag = self.cursor.peek();
        // A number on the next line can begin an expression of its own.
        if (tag == .int_literal and self.cursor.precededByNewline()) return null;
        return if (isFieldName(tag)) self.cursor.advance() else null;
    }

    fn atContract(self: *const Parser) bool {
        return switch (self.cursor.peek()) {
            .keyword_borrows, .keyword_carries, .keyword_retains => true,
            else => false,
        };
    }

    fn parseContract(self: *Parser, contracts: *std.ArrayList(node.Contract)) !void {
        const at = self.cursor.current();
        const kind: @FieldType(node.Contract, "kind") = switch (self.cursor.peek()) {
            .keyword_borrows => .borrows,
            .keyword_carries => .carries,
            .keyword_retains => .retains,
            else => unreachable,
        };
        _ = self.cursor.advance();
        if (self.cursor.eat(.l_paren) == null) {
            try self.reportAt(.s_bracket, self.cursor.current(), "expected `(`", "a contract lists its sources in parentheses");
            return;
        }
        if (kind == .carries and self.cursor.at(.r_paren)) {
            try contracts.append(self.gpa, .{ .kind = kind, .at = at, .source = .empty });
        }
        var target: node.ContractPath = .empty;
        if (kind != .retains and self.cursor.eat(.dot) != null) {
            target = try self.parseContractPath(true);
            if (self.cursor.eat(.colon) == null) {
                try self.reportAt(.s_type, self.cursor.current(), "expected `:`", "a result target precedes its sources");
            }
        }
        var destination: node.ContractPath = .empty;
        if (kind == .retains) {
            destination = try self.parseContractPath(false);
            if (self.cursor.eat(.colon) == null) {
                try self.reportAt(.s_type, self.cursor.current(), "expected `:`", "retention names a destination before its sources");
            }
        }
        const source_start = contracts.items.len;
        while (!self.cursor.atEnd() and !self.cursor.at(.r_paren)) {
            const borrows_source = kind == .retains and self.cursor.eat(.keyword_borrow) != null;
            const source = try self.parseContractPath(false);
            try contracts.append(self.gpa, .{ .kind = kind, .at = at, .source = source, .target = target, .destination = destination, .borrows_source = borrows_source });
            if (self.cursor.eat(.comma) == null) break;
        }
        if (contracts.items.len == source_start and (kind != .carries or target.root != .none)) {
            try self.reportAt(.s_name, self.cursor.current(), "expected a contract source", "only `carries()` may omit its sources");
        }
        if (self.cursor.eat(.r_paren) == null) {
            try self.reportAt(.s_bracket, self.cursor.current(), "expected `)`", "a contract's source list ends here");
            return;
        }
    }

    // A callable type can end inside another comma-separated list. Leave
    // its separator in place when another type or parameter follows it.
    fn commaEndsContracts(self: *Parser) bool {
        const saved = self.cursor;
        defer self.cursor = saved;
        _ = self.cursor.advance();
        return switch (self.cursor.peek()) {
            .l_brace,
            .eof,
            .semicolon,
            .equal,
            .colon,
            .plus,
            .keyword_where,
            => true,
            // An unnamed fn starts another callable type; a named fn starts
            // the next declaration after the type containing these contracts.
            .keyword_fn => self.cursor.peekAt(1) == .identifier,
            else => self.atDeclaration(),
        };
    }

    fn consumePendingContractComma(self: *Parser) void {
        if (self.cursor.current() != self.pending_contract_comma) return;
        self.builder.contracts.items[self.pending_contract_index].trailing_comma = self.cursor.current();
        _ = self.cursor.eat(.comma);
    }

    fn parseContracts(self: *Parser) !node.ContractRange {
        var pending_comma: TokenId = .none;
        var contracts: std.ArrayList(node.Contract) = .empty;
        defer contracts.deinit(self.gpa);
        if (self.cursor.at(.keyword_where) and switch (self.cursor.peekAt(1)) {
            .keyword_borrows, .keyword_carries, .keyword_retains => true,
            else => false,
        }) {
            _ = self.cursor.advance();
            while (self.atContract()) {
                try self.parseContract(&contracts);
                if (!self.cursor.at(.comma)) break;
                const next_is_contract = switch (self.cursor.peekAt(1)) {
                    .keyword_borrows, .keyword_carries, .keyword_retains => true,
                    else => false,
                };
                if (!next_is_contract) {
                    if (self.commaEndsContracts()) {
                        if (contracts.items.len > 0) contracts.items[contracts.items.len - 1].trailing_comma = self.cursor.current();
                        _ = self.cursor.advance();
                    } else {
                        pending_comma = self.cursor.current();
                    }
                    break;
                }
                _ = self.cursor.advance();
            }
        }
        const start: u32 = @intCast(self.builder.contracts.items.len);
        try self.builder.contracts.appendSlice(self.gpa, contracts.items);
        if (pending_comma != .none and contracts.items.len > 0) {
            self.pending_contract_comma = pending_comma;
            self.pending_contract_index = self.builder.contracts.items.len - 1;
        }
        return .{ .start = start, .end = @intCast(self.builder.contracts.items.len) };
    }

    const FunctionWhere = struct {
        at: TokenId = .none,
        contracts: node.ContractRange = .{},
        predicates: node.WherePredicateRange = .empty,
        preconditions: node.PreconditionRange = .empty,
    };

    fn parseFunctionWhere(self: *Parser) !FunctionWhere {
        const at = self.cursor.eat(.keyword_where) orelse return .{};
        var contracts: std.ArrayList(node.Contract) = .empty;
        defer contracts.deinit(self.gpa);
        const predicate_start = self.builder.wherePredicateMark();
        var preconditions: std.ArrayList(node.Precondition) = .empty;
        defer preconditions.deinit(self.gpa);
        var count: usize = 0;
        while (!self.cursor.atEnd() and !self.cursor.at(.l_brace) and !self.cursor.at(.r_brace)) {
            if (self.cursor.at(.identifier) and std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), token.contextual_words.function_precondition)) {
                try preconditions.append(self.gpa, try self.parsePrecondition());
            } else if (self.atContract()) {
                try self.parseContract(&contracts);
            } else {
                try self.parseWherePredicate();
            }
            count += 1;
            if (self.cursor.eat(.comma) == null) break;
            if (self.cursor.precededByNewline() and self.atDeclaration()) break;
        }
        if (count == 0) try self.reportAt(.s_type, self.cursor.current(), "expected a where item", "a `where` clause contains a contract or type predicate");
        const contract_start: u32 = @intCast(self.builder.contracts.items.len);
        try self.builder.contracts.appendSlice(self.gpa, contracts.items);
        const precondition_start: u32 = @intCast(self.builder.preconditions.items.len);
        try self.builder.preconditions.appendSlice(self.gpa, preconditions.items);
        return .{
            .at = at,
            .contracts = .{ .start = contract_start, .end = @intCast(self.builder.contracts.items.len) },
            .predicates = .{ .start = predicate_start, .end = self.builder.wherePredicateMark() },
            .preconditions = .{ .start = precondition_start, .end = @intCast(self.builder.preconditions.items.len) },
        };
    }

    fn parsePrecondition(self: *Parser) !node.Precondition {
        const at = self.cursor.advance();
        if (self.cursor.eat(.l_paren) == null) {
            try self.reportAt(.s_bracket, self.cursor.current(), "expected `(`", "a precondition encloses its predicate in parentheses");
            return .{ .at = at, .condition = try self.builder.addExpr(.{ .tag = .err, .main_token = at, .token_range = self.rangeFrom(at), .data = .{ .none = {} } }), .close = .none };
        }
        const condition = if (self.cursor.at(.r_paren)) missing: {
            const token_at = self.cursor.current();
            try self.reportAt(.s_expr, token_at, "expected a precondition predicate", "write a Boolean expression inside `requires(...)`");
            break :missing try self.builder.addExpr(.{ .tag = .err, .main_token = token_at, .token_range = .{ .start = token_at, .end = TokenId.at(token_at.index() + 1) }, .data = .{ .none = {} } });
        } else try self.parseExpr(0);
        const close = self.cursor.eat(.r_paren) orelse missing: {
            try self.reportAt(.s_bracket, self.cursor.current(), "expected `)`", "a precondition predicate ends here");
            break :missing TokenId.none;
        };
        return .{ .at = at, .condition = condition, .close = close };
    }

    fn parseWherePredicate(self: *Parser) !void {
        const subject = try self.parseWrittenType();
        // `A = B` is read as the equality it misspells, so the clause and the
        // declaration after it parse and the one mistake is one report.
        if (self.cursor.at(.equal_equal) or self.cursor.at(.equal)) {
            if (self.cursor.eat(.equal)) |operator| {
                try self.reportAt(.s_type, operator, "expected `:` or `==`", "write `==` to say two types are the same");
            } else _ = self.cursor.advance();
            const equals = try self.parseWrittenType();
            try self.builder.addWherePredicate(.{ .subject = subject, .bounds = .{ .start = self.builder.boundMark(), .end = self.builder.boundMark() }, .equals = equals });
            return;
        }
        if (!self.cursor.at(.colon)) {
            try self.reportAt(.s_type, self.cursor.current(), "expected `:` or `==`", "a where predicate bounds its subject or equates it with another type");
        }
        const bounds = try self.parseBounds();
        try self.builder.addWherePredicate(.{ .subject = subject, .bounds = bounds });
    }

    /// The comma-delimited predicates after a declaration head.
    fn parseWherePredicates(self: *Parser) !node.WherePredicateRange {
        const start = self.builder.wherePredicateMark();
        while (!self.cursor.atEnd() and !self.cursor.at(.l_brace) and !self.cursor.at(.r_brace)) {
            try self.parseWherePredicate();
            if (self.cursor.eat(.comma) == null) break;
            // A trailing comma before the `)` that closes a derive item.
            if (self.cursor.at(.r_paren)) break;
            if (self.atDelegation() and self.cursor.peekAt(1) == .identifier) break;
            if (self.cursor.precededByNewline() and self.atDeclaration()) break;
        }
        const end = self.builder.wherePredicateMark();
        if (end == start) {
            try self.reportAt(
                .s_type,
                self.cursor.current(),
                "expected a type",
                "a `where` clause contains at least one predicate",
            );
        }
        return .{ .start = start, .end = end };
    }

    /// Where a declaration with no body ends: at a newline, at the brace that
    /// closes what holds it, or at the `;` that separates two sharing a line.
    ///
    /// One routine for every such declaration, because there is one rule.
    /// A member form added to the language reads its own end by calling this,
    /// rather than growing a second answer that agrees with this one until it
    /// does not -- which is how a form came to end wherever it liked while `;`
    /// after it was refused.
    fn endBodilessDecl(self: *Parser, ends: []const u8) !void {
        if (self.cursor.eat(.semicolon) != null) return;
        if (!self.cursor.precededByNewline() and !self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
            try self.reportAt(
                .s_separator,
                self.cursor.current(),
                "expected `;` or a newline",
                ends,
            );
        }
        try self.noteContinuation();
    }

    /// The token the cursor has just moved past, which is the last one of
    /// whatever was read immediately before.
    fn justPassed(self: *const Parser) TokenId {
        if (self.cursor.index == 0) return .none;
        return TokenId.at(self.cursor.index - 1);
    }

    /// `[u8, Handle[T]]`, after a written type.
    ///
    /// Recursive, because an argument is a written type in its own right.
    /// Returns an empty range where no bracket follows, which is every
    /// annotation that names a type taking no arguments.
    ///
    /// A written type is read by the same recursion an expression is, and
    /// spends a stack frame the same way, so it is bounded by the same number
    /// rather than by a second one that has to be remembered.
    /// A written type, in whichever form it was written.
    ///
    /// **Every written type in the language enters the compiler here.** This is
    /// the grammar of types rather than a helper beside it, so a form added to
    /// the language is added here and nowhere else.
    ///
    /// One reader, because there is one grammar. Each site used to eat a name
    /// and then ask for arguments, which is the same three lines a dozen times
    /// -- and a form with no name at all could not have been added to twelve
    /// places without one of them being missed.
    fn parseWrittenType(self: *Parser) std.mem.Allocator.Error!node.TypeRef {
        const may_split = self.result_may_split;
        self.result_may_split = false;
        const outer_deepest = self.deepest;
        const root_type = self.written_type_depth == 0;
        self.written_type_depth += 1;
        defer self.written_type_depth -= 1;
        var measure = Measure.begin(self);
        defer {
            measure.operand();
            measure.finish();
            if (root_type) self.deepest = outer_deepest;
        }
        if (self.cursor.at(.keyword_borrow)) {
            const at = self.cursor.current();
            if (self.atNestingLimit()) {
                return self.refuseTheType(at, at, "this borrow type nests too deeply");
            }
            self.depth += 1;
            if (self.written_type_depth != 0) self.deepest = @max(self.deepest, self.depth);
            defer self.depth -= 1;
            _ = self.cursor.advance();
            const referent = try self.parseWrittenType();
            const start = self.builder.typeRefMark();
            try self.builder.addTypeRef(referent);
            return .{ .kind = .borrow, .at = at, .name = .none, .args = .{ .start = start, .end = start + 1 } };
        }
        const qualified_at = self.cursor.current();
        const first_qualifier = self.arrayTypeQualifier();
        var qualifiers = std.EnumSet(ArrayTypeQualifier).initEmpty();
        while (self.arrayTypeQualifier()) |qualifier| {
            const at = self.cursor.advance();
            _ = self.cursor.advance();
            if (qualifiers.contains(qualifier)) {
                try self.reportAt(.s_type, at, "an array type repeats its qualifier", "write the qualifier once");
            }
            qualifiers.insert(qualifier);
        }
        const fixed_array = self.cursor.at(.l_bracket);
        var base = if (fixed_array)
            try self.parseArrayType()
        else if (self.cursor.at(.l_paren))
            try self.parseUnitType()
        else if (self.startsCallableType())
            try self.parseCallableType()
        else
            try self.parseNamedType();
        if (fixed_array and first_qualifier != null) {
            base.simd = qualifiers.contains(.simd);
            base.soa = qualifiers.contains(.soa);
            base.at = qualified_at;
        }
        measure.operand();
        var reported_split = false;
        while (self.cursor.at(.dot)) {
            if (self.regionEndsAtALineBreak()) {
                if (!may_split or self.cursor.peekAt(1) != .identifier) break;
                if (!reported_split) {
                    reported_split = true;
                    try self.reportAt(
                        .s_separator,
                        self.cursor.current(),
                        "a line break ends a result type",
                        "move this selection to the end of the line above",
                    );
                }
            }
            const dot = self.cursor.advance();
            const selected = self.cursor.current();
            if (!measure.wrap()) {
                return self.refuseTheType(selected, base.at, "this selected type nests too deeply");
            }
            const name = self.cursor.eat(.identifier) orelse blk: {
                try self.reportAt(.s_type, selected, "expected a name", "a selected type names a member after the dot");
                break :blk TokenId.none;
            };
            const arguments = if (name != .none) try self.parseTypeArgs() else node.TypeRefRange.empty;
            measure.operand();
            const base_id = node.TypeRefId.at(self.builder.typeRefMark());
            try self.builder.addTypeRef(base);
            base = .{ .kind = .selection, .at = base.at, .name = name, .base = base_id, .dot = dot, .args = arguments };
            if (name == .none) break;
        }
        // Only the author knows whether the line below was meant as part of
        // the type, so the type the declaration was read with is none at all:
        // either reading checked on would refuse what follows a second time,
        // for a mistake already reported here.
        if (reported_split) return .{ .at = base.at, .name = .none };
        if (!fixed_array) if (first_qualifier) |qualifier| {
            if ((base.kind == .named or base.kind == .selection) and base.args.start != base.args.end) {
                base.simd = qualifiers.contains(.simd);
                base.soa = qualifiers.contains(.soa);
                base.at = qualified_at;
            } else {
                switch (qualifier) {
                    .simd => try self.reportAt(.s_type, qualified_at, "SIMD qualification requires an array or an applied collection type", "write `@simd [T; N]` or qualify the applied collection type"),
                    .soa => try self.reportAt(.s_type, qualified_at, "SoA qualification requires an array or an applied collection type", "write `@soa [T; N]` or qualify the applied collection type"),
                }
            }
        };
        return base;
    }

    fn parseNamedType(self: *Parser) std.mem.Allocator.Error!node.TypeRef {
        const head = self.cursor.current();
        if (!self.cursor.at(.identifier) and !self.cursor.at(.keyword_reflect)) {
            const introduces: []const u8 = switch (self.cursor.previousTag()) {
                .equal => "an `=` settles a declared type",
                .arrow => "a `->` is followed by a result type",
                else => "a `:` introduces a type",
            };
            try self.reportAt(.s_type, head, "expected a type", introduces);
            return .{ .at = head, .name = .none };
        }
        _ = self.cursor.advance();
        // A name left without its arguments would be reported for having
        // none, so the type is refused whole.
        if (self.cursor.at(.l_bracket) and self.atNestingLimit()) {
            return self.refuseTheType(self.cursor.current(), head, "this type nests too deeply");
        }
        return .{ .at = head, .name = head, .args = try self.parseTypeArgs() };
    }

    /// Refuses the written type beginning at `start` with [S-Nesting] at
    /// `at`, and steps over that type and nothing after it.
    ///
    /// What encloses the type still expects what follows it: an array its
    /// `; N]`, a parameter list its next parameter. Stepping to the enclosing
    /// closer instead takes those away, and each encloser then reports the
    /// part it cannot find. The type that stands here names nothing and
    /// records how far the parser stepped, so the names written in the tokens
    /// it holds no node for can still be found.
    fn refuseTheType(self: *Parser, at: TokenId, start: TokenId, what: []const u8) std.mem.Allocator.Error!node.TypeRef {
        try self.reportNesting(at, what);
        self.cursor.seek(@intCast(start.index()));
        self.skipWrittenType();
        return .{ .at = start, .name = .none, .stepped_to = self.cursor.current() };
    }

    /// Steps over one written type by its tokens, building nothing: `borrow`
    /// and a callable's convention before what they apply to, a callable's
    /// parameters and its result, a bracketed or parenthesised group, and a
    /// name with its arguments and the members selected from it.
    ///
    /// A loop, since a chain of `borrow` or of results may be as long as the
    /// file. Each token is read once.
    fn skipWrittenType(self: *Parser) void {
        while (true) switch (self.cursor.peek()) {
            .keyword_borrow => _ = self.cursor.advance(),
            .keyword_read, .keyword_inout, .keyword_sink => {
                if (self.cursor.peekAt(1) != .keyword_fn) return;
                _ = self.cursor.advance();
            },
            .keyword_fn => {
                _ = self.cursor.advance();
                if (self.cursor.at(.l_paren)) self.skipGroup();
                if (self.cursor.eat(.arrow) == null) return;
            },
            .l_bracket, .l_paren => return self.skipGroup(),
            .identifier => {
                _ = self.cursor.advance();
                if (self.cursor.at(.l_bracket)) self.skipGroup();
                while (self.cursor.at(.dot) and self.cursor.peekAt(1) == .identifier) {
                    _ = self.cursor.advance();
                    _ = self.cursor.advance();
                    if (self.cursor.at(.l_bracket)) self.skipGroup();
                }
                return;
            },
            else => return,
        };
    }

    /// Steps over the group the cursor opens, through its closer, or to the
    /// end of the file where it is never closed.
    fn skipGroup(self: *Parser) void {
        var depth: u32 = 0;
        while (!self.cursor.atEnd()) {
            const nesting = self.cursor.peek().nesting();
            _ = self.cursor.advance();
            if (nesting == 1) depth += 1;
            if (nesting == -1) {
                depth -= 1;
                if (depth == 0) return;
            }
        }
    }

    fn startsWrittenType(self: *const Parser) bool {
        return self.cursor.at(.identifier) or self.cursor.at(.keyword_reflect) or self.cursor.at(.l_bracket) or
            self.cursor.at(.l_paren) or self.cursor.at(.keyword_borrow) or
            self.startsCallableType() or self.arrayTypeQualifier() != null;
    }

    const ArrayTypeQualifier = enum { simd, soa };

    fn arrayTypeQualifier(self: *const Parser) ?ArrayTypeQualifier {
        if (!self.cursor.at(.at_sign)) return null;
        var look = self.cursor;
        _ = look.advance();
        if (!look.at(.identifier)) return null;
        const spelling = look.textOf(look.current());
        if (std.mem.eql(u8, spelling, "simd")) return .simd;
        if (std.mem.eql(u8, spelling, "soa")) return .soa;
        return null;
    }

    fn startsCallableType(self: *const Parser) bool {
        return self.cursor.at(.keyword_fn) or
            ((self.cursor.at(.keyword_read) or self.cursor.at(.keyword_inout) or self.cursor.at(.keyword_sink)) and self.cursor.peekAt(1) == .keyword_fn);
    }

    fn parseCallableType(self: *Parser) std.mem.Allocator.Error!node.TypeRef {
        const at = self.cursor.current();
        if (self.atNestingLimit()) {
            return self.refuseTheType(at, at, "this callable type nests too deeply");
        }
        self.depth += 1;
        if (self.written_type_depth != 0) self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;

        var invocation_token = TokenId.none;
        const invocation: node.Convention = switch (self.cursor.peek()) {
            .keyword_read, .keyword_inout, .keyword_sink => blk: {
                invocation_token = self.cursor.advance();
                break :blk switch (self.cursor.tags[invocation_token.index()]) {
                    .keyword_inout => .inout,
                    .keyword_sink => .sink,
                    else => .read,
                };
            },
            else => .read,
        };
        _ = self.cursor.advance();
        const params = try self.parseParams(.callable_type);
        // No `->` is a callable type returning `()`, as it is for a function.
        var result: node.TypeRef = .{ .name = .none };
        if (self.cursor.eat(.arrow)) |arrow| {
            if (!try self.refuseWrittenUnit(arrow, omitted_unit_label, remove_written_unit, null)) result = try self.parseWrittenType();
        }
        const contracts = try self.parseContracts();
        const callable = try self.builder.addCallableType(.{ .at = at, .invocation = invocation, .invocation_token = invocation_token, .params = params, .result = result, .contracts = contracts });
        return .{ .kind = .callable, .at = at, .name = .none, .callable = callable };
    }

    /// `()`, the type of a value with nothing in it.
    ///
    /// Recorded as the `(` that opens it rather than as a name, because there
    /// is no name: it is punctuation, no module declares it, and the checker
    /// reads the token's tag rather than looking anything up.
    ///
    /// Read here rather than at the one place that used to need it. A return
    /// type was that place, on the reasoning that a parameter or a binding of
    /// this type would carry no value -- true, and it stopped covering the
    /// case the moment a type argument could be one. `Result[(), IoError]` is
    /// what a call answers when it can fail and has nothing to report on
    /// success, and there is no other way to spell it.
    fn parseUnitType(self: *Parser) std.mem.Allocator.Error!node.TypeRef {
        const open = self.cursor.current();
        _ = self.cursor.advance();
        if (self.cursor.eat(.r_paren) != null) return .{ .at = open, .name = open };
        if (self.atNestingLimit()) {
            return self.refuseTheType(open, open, "this grouped type nests too deeply");
        }
        self.depth += 1;
        if (self.written_type_depth != 0) self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;
        const inner = try self.parseWrittenType();
        // A comma after the inner type makes a tuple type, unless it is the
        // trailing comma of a callable type's contracts and closes the group.
        if (self.cursor.at(.comma) and !self.closesContracts()) return self.parseTupleType(open, inner);
        self.consumePendingContractComma();
        const close = self.cursor.eat(.r_paren) orelse blk: {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "a grouped type ends here");
            break :blk self.justPassed();
        };
        const start = self.builder.typeRefMark();
        try self.builder.addTypeRef(inner);
        return .{ .kind = .grouped, .at = open, .name = close, .args = .{ .start = start, .end = start + 1 } };
    }

    /// Whether the current comma is a callable type's trailing contract comma
    /// with the `)` of an enclosing group or tuple type right after it.
    fn closesContracts(self: *const Parser) bool {
        return self.cursor.current() == self.pending_contract_comma and self.cursor.peekAt(1) == .r_paren;
    }

    /// The rest of `(A, B, …)`, from the comma after its first component.
    /// Already one level below the `(`, which `parseUnitType` counted.
    fn parseTupleType(self: *Parser, open: TokenId, first: node.TypeRef) std.mem.Allocator.Error!node.TypeRef {
        // Components are read before the range is claimed, because a nested
        // type appends to the same table and would otherwise land inside this
        // run.
        var components: std.ArrayList(node.TypeRef) = .empty;
        defer components.deinit(self.gpa);
        try components.append(self.gpa, first);

        while (self.cursor.eat(.comma) != null) {
            if (self.cursor.at(.r_paren) or self.cursor.atEnd()) break;
            try components.append(self.gpa, try self.parseWrittenType());
            if (self.closesContracts()) self.consumePendingContractComma();
        }

        if (self.cursor.eat(.r_paren) != null) {
            try self.checkTupleArity(open, components.items.len, one_component_help);
        } else if (!try self.skipPastMissingComma(open, "a tuple type separates its components with commas")) {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "a tuple type ends here");
        }

        const start: u32 = @intCast(self.builder.typeRefMark());
        for (components.items) |component| try self.builder.addTypeRef(component);
        const end: u32 = @intCast(self.builder.typeRefMark());
        return .{ .kind = .tuple, .at = open, .name = .none, .args = .{ .start = start, .end = end } };
    }

    test "a tuple type is read after its first comma, and a malformed one is one report" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        // A callable type's trailing contract comma before `)` closes a group.
        try testing.expectEqualSlices(?Code, &.{}, try codesOf(gpa, "fn f(_p: (UInt8, (Bool, Str),), _g: (fn() -> UInt8 where\n    carries(),\n)) -> UInt8 { 0 }\n"));

        const refused = [_][]const u8{ "(UInt8,)", "(A, A, A, A, A, A, A, A, A)", "(UInt8, Bool Str)" };
        for (refused) |written| {
            const text = try std.fmt.allocPrint(gpa, "fn f(_p: {s}) -> UInt8 {{ 0 }}\n", .{written});
            try testing.expectEqualSlices(?Code, &.{.s_tuple}, try codesOf(gpa, text));
        }

        // An unclosed tuple or grouped type is a parenthesis never closed.
        for ([_][]const u8{ "(UInt8, UInt8", "(UInt8" }) |written| {
            const text = try std.fmt.allocPrint(gpa, "fn f() -> UInt8 {{\n    let _p: {s} = 1\n    0\n}}\n", .{written});
            try testing.expectEqualSlices(?Code, &.{.s_paren}, try codesOf(gpa, text));
        }
    }

    /// `[T; N]`. The element is one entry in the range a named type's arguments
    /// use, so nothing nests differently than it already did.
    fn parseArrayType(self: *Parser) std.mem.Allocator.Error!node.TypeRef {
        const open = self.cursor.current();
        if (self.atNestingLimit()) {
            return self.refuseTheType(open, open, "this type nests too deeply");
        }
        self.depth += 1;
        if (self.written_type_depth != 0) self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;

        _ = self.cursor.advance();

        // The element is read before the range is claimed, for the reason an
        // argument is: it appends to the same table and would otherwise land
        // inside its own parent's run.
        const element = try self.parseWrittenType();
        const start: u32 = @intCast(self.builder.typeRefMark());
        try self.builder.addTypeRef(element);
        const args: node.TypeRefRange = .{ .start = start, .end = start + 1 };

        if (self.cursor.eat(.semicolon) == null) {
            try self.reportAt(
                .s_bracket,
                self.cursor.current(),
                "expected `;`",
                "an array type is written `[T; N]`",
            );
            return .{ .kind = .array, .at = open, .name = .none, .args = args };
        }

        const inferred_length: TokenId = if (self.cursor.at(.identifier) and
            std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), "_"))
            self.cursor.advance()
        else
            .none;
        const length = if (inferred_length == .none) try self.parseTypeExpression() else ExprId.none;

        if (self.cursor.eat(.r_bracket) == null) {
            try self.reportAt(
                .s_bracket,
                self.cursor.current(),
                "expected `]`",
                "an array type is written `[T; N]`",
            );
        }

        return .{ .kind = .array, .at = open, .name = .none, .args = args, .length = length, .inferred_length = inferred_length };
    }

    fn parseTypeArgs(self: *Parser) std.mem.Allocator.Error!node.TypeRefRange {
        if (!self.cursor.at(.l_bracket)) return node.TypeRefRange.empty;
        if (self.atNestingLimit()) {
            try self.refuseToDescend(self.cursor.current(), "this type nests too deeply");
            return node.TypeRefRange.empty;
        }
        // Type measurements are isolated from enclosing expression heights.
        self.depth += 1;
        if (self.written_type_depth != 0) self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;

        const open = self.cursor.advance();

        // Children are read before the range is claimed, because a nested
        // argument appends to the same table and would otherwise land inside
        // its parent's run.
        var written: std.ArrayList(node.TypeRef) = .empty;
        defer written.deinit(self.gpa);

        while (!self.cursor.atEnd() and !self.cursor.at(.r_bracket)) {
            const name = self.cursor.current();
            if (self.startsLengthArgument()) {
                const length = try self.parseTypeExpression();
                try written.append(self.gpa, node.lengthArgument(self.builder, name, length));
                if (self.cursor.eat(.comma) == null) break;
                continue;
            }
            if (!self.startsWrittenType()) {
                try self.reportAt(.s_type, name, "expected a type", "an argument is a type");
                // The argument stands as a missing type, so later passes see
                // the list's length without reporting the same argument again.
                // What remains of a balanced list is part of this mistake.
                try written.append(self.gpa, .{ .at = name, .name = .none });
                if (self.delimiterEnd(open)) |close| self.cursor.seek(@intCast(close.index()));
                break;
            }
            // Through the one reader, so an argument is whatever a type is.
            // Reading a head and its own arguments here was a second grammar
            // of types, and it did not know the form that has no head.
            try written.append(self.gpa, try self.parseWrittenType());
            if (self.cursor.eat(.comma) == null) break;
        }

        if (self.cursor.eat(.r_bracket) == null) {
            try self.reportAt(.s_type, self.cursor.current(), "expected `]`", "an argument list is closed");
        }

        const start = self.builder.typeRefMark();
        for (written.items) |r| try self.builder.addTypeRef(r);
        return .{ .start = start, .end = self.builder.typeRefMark() };
    }

    /// Whether a generic argument starting here is a length rather than a
    /// type. Case decides it: a type's name, and the last name of a path to
    /// one, is capitalised, and a value's is not. An integer literal starts
    /// a length too.
    fn startsLengthArgument(self: *const Parser) bool {
        if (self.cursor.at(.l_bracket) or self.cursor.at(.l_paren) or
            self.startsCallableType() or self.cursor.at(.keyword_borrow)) return false;
        if (self.cursor.at(.int_literal)) return true;
        if (!self.cursor.at(.identifier)) return false;
        var offset: u32 = 0;
        while (self.cursor.peekAt(offset + 1) == .dot and self.cursor.peekAt(offset + 2) == .identifier) offset += 2;
        const last = self.cursor.textOf(self.cursor.ahead(offset) orelse return false);
        return name_case.of(last) == .lower;
    }

    /// `[T]`, `[T: Copyable + Weigh]`, or `[A: Allocator = SystemAllocator]`,
    /// after a declaration's name.
    ///
    /// Each bound is recorded as a name and the arguments written after it.
    /// Whether the name is a universe or a trait is a question about names, and
    /// the parser answers none of those -- the resolver classifies the list,
    /// exactly as it decides whether a selection is a field or a variant.
    ///
    /// A default is a type written after the bounds. It is recorded only where
    /// `defaults` admits one, trails every parameter without one and names no
    /// parameter of this list, and each way of breaking that is [T-ArgumentDefault]
    /// reported here: the rule is about the list, and the list is read once.
    fn parseTypeParams(self: *Parser, defaults: DefaultsAdmitted) !node.TypeParamRange {
        const start = self.builder.typeParamMark();
        if (!self.cursor.at(.l_bracket)) return .{ .start = start, .end = start };
        _ = self.cursor.advance();

        var defaulted: ?TokenId = null;
        while (!self.cursor.atEnd() and !self.cursor.at(.r_bracket)) {
            // Before the name, the way every modifier in the language sits
            // before what it modifies. Whether it may be said here at all is
            // the resolver's question, which knows what the parameter names.
            const phantom = self.cursor.eat(.keyword_phantom) != null;
            if (self.cursor.at(.keyword_let)) {
                if (try self.parseLengthParam(phantom, defaults, &defaulted)) |parameter| {
                    try self.builder.addTypeParam(parameter);
                }
                if (self.cursor.eat(.comma) == null) break;
                continue;
            }
            const at = self.cursor.current();
            const name = try self.expectName(.s_name, "expected a name", "a type parameter is a name");
            if (name == .none) break;
            // A keyword taken in a name's place declares no parameter, so
            // nothing reports it unused or asks what it stands for.
            if (self.cursor.tags[at.index()] != .identifier) {
                _ = try self.parseBounds();
                if (self.cursor.eat(.comma) == null) break;
                continue;
            }

            const bounds = try self.parseBounds();
            var default: node.TypeRef = .{ .name = .none };
            if (self.cursor.at(.equal)) {
                const equal = self.cursor.advance();
                const written = try self.parseWrittenType();
                if (defaults == .refused) {
                    try self.reportAt(
                        .t_argument_default,
                        equal,
                        "only a struct, an enum or an alias gives a type parameter a default",
                        "this declaration's type arguments are written or settled by a call",
                    );
                } else {
                    default = written;
                    if (defaulted == null) defaulted = name;
                }
            } else if (defaulted != null) {
                try self.reportAt(
                    .t_argument_default,
                    name,
                    "a type parameter without a default cannot follow one that has a default",
                    "give it a default, or declare it before the defaulted parameters",
                );
            }

            try self.builder.addTypeParam(.{
                .name = name,
                .bounds = bounds,
                .phantom = phantom,
                .default = default,
            });

            if (self.cursor.eat(.comma) == null) break;
        }

        if (self.cursor.eat(.r_bracket) == null) {
            try self.reportAt(.s_params, self.cursor.current(), "expected `]`", "a type parameter list is closed");
        }

        try self.refuseDefaultsNamingAParameter(.{ .start = start, .end = self.builder.typeParamMark() });
        return .{ .start = start, .end = self.builder.typeParamMark() };
    }

    /// `let n: UInt64`, `let n: UInt64 = 16`: a length parameter, the cursor
    /// on `let`. The written type is checked against `UInt64` by the checker,
    /// which knows what the name means. Null where no name follows `let`.
    fn parseLengthParam(
        self: *Parser,
        phantom: bool,
        defaults: DefaultsAdmitted,
        defaulted: *?TokenId,
    ) !?node.TypeParam {
        _ = self.cursor.advance();
        const at = self.cursor.current();
        const name = try self.expectName(.s_name, "expected a name", "a length parameter is written `let n: UInt64`");
        if (name == .none) return null;
        if (self.cursor.tags[at.index()] != .identifier) return null;
        var length_type: node.TypeRef = .{ .at = self.cursor.current(), .name = .none };
        if (self.cursor.eat(.colon) == null) {
            try self.reportAt(.s_params, self.cursor.current(), "expected `:`", "a length parameter is written `let n: UInt64`");
        } else {
            length_type = try self.parseWrittenType();
        }
        var default: node.TypeRef = .{ .name = .none };
        if (self.cursor.at(.equal)) {
            const equal = self.cursor.advance();
            const value_at = self.cursor.current();
            const value = try self.parseFull();
            if (defaults == .refused) {
                try self.reportAt(
                    .t_argument_default,
                    equal,
                    "only a struct, an enum or an alias gives a length parameter a default",
                    "this declaration's lengths are written or settled by a call",
                );
            } else {
                default = .{ .kind = .length_argument, .at = value_at, .name = .none, .length = value };
                if (defaulted.* == null) defaulted.* = name;
            }
        } else if (defaulted.* != null) {
            try self.reportAt(
                .t_argument_default,
                name,
                "a type parameter without a default cannot follow one that has a default",
                "give it a default, or declare it before the defaulted parameters",
            );
        }
        return .{
            .name = name,
            .bounds = .empty,
            .phantom = phantom,
            .default = default,
            .kind = .length,
            .length_type = length_type,
        };
    }

    /// Whether a declaration's type parameter list may give a parameter a
    /// default type argument.
    const DefaultsAdmitted = enum { admitted, refused };

    /// [T-ArgumentDefault] for a default that names a parameter of its own
    /// list: a default is a type read where the declaration is, so it fills an
    /// omission the same way whatever the other arguments are.
    ///
    /// **Bound:** the list's parameters once per default written in it.
    fn refuseDefaultsNamingAParameter(self: *Parser, range: node.TypeParamRange) !void {
        const declared = self.builder.typeParams(range);
        for (declared) |parameter| {
            if (!parameter.default.wasWritten()) continue;
            for (declared) |other| {
                if (self.typeNames(parameter.default, self.cursor.textOf(other.name)) == 0) continue;
                try self.reportAt(
                    .t_argument_default,
                    parameter.default.at,
                    if (parameter.kind == .length)
                        "a default is a constant that names no parameter"
                    else
                        "a default is a type that names no type parameter",
                    "this names a parameter of the same list",
                );
                break;
            }
        }
    }

    /// `: A + B` after a name, and the empty range where no `:` follows.
    ///
    /// One reader for every position a bound is written in -- a type parameter
    /// and a trait's declared type -- because a bound is one form. Two readers
    /// would be two grammars for it, and the second position would inherit
    /// nothing a later one gains.
    ///
    /// **Bound:** the names written after the `:`.
    fn parseBounds(self: *Parser) !node.BoundRange {
        const start = self.builder.boundMark();
        if (self.cursor.eat(.colon) == null) return .{ .start = start, .end = start };

        return self.parseBoundList(start);
    }

    fn parseBoundList(self: *Parser, start: u32) !node.BoundRange {
        while (!self.cursor.atEnd()) {
            const bound = self.cursor.current();
            if (self.atTemplateRequirementBoundary()) {
                try self.reportAt(.s_name, bound, "expected a name", "a bound names a universe or a trait");
                break;
            }
            if (self.startsCallableType()) {
                const callable = try self.parseCallableType();
                try self.builder.addBound(.{ .kind = .callable, .callable = callable.callable });
            } else if (self.cursor.at(.identifier)) {
                try self.builder.addBound(.{ .named = try self.parseTraitRef("expected a name", "a bound names a universe or a trait") });
            } else {
                try self.reportAt(.s_name, bound, "expected a name", "a bound names a universe or a trait");
                break;
            }
            if (self.cursor.eat(.plus) == null) break;
        }
        return .{ .start = start, .end = self.builder.boundMark() };
    }

    fn atTemplateRequirementBoundary(self: *const Parser) bool {
        if (!self.atDeclaration()) return false;
        return !self.cursor.at(.keyword_fn) or self.cursor.peekAt(1) != .l_paren;
    }

    /// Template-only requirements written after `where`.
    fn parseTemplateRequirements(self: *Parser) !node.TemplateRequirementRange {
        const start = self.builder.templateRequirementMark();

        while (!self.cursor.atEnd() and !self.cursor.at(.l_brace) and
            !self.cursor.at(.r_brace) and !self.atTemplateRequirementBoundary())
        {
            const reflect = self.cursor.current();
            if (self.cursor.eat(.keyword_reflect) == null) {
                try self.reportAt(.s_name, reflect, "expected `reflect.components`", "a template requirement applies a bound to every reflected component");
                break;
            }
            if (self.cursor.eat(.dot) == null) {
                try self.reportAt(.s_entry, self.cursor.current(), "expected `.` after `reflect`", "a template requirement names `reflect.components`");
            }

            const selector = self.cursor.current();
            const selector_text = self.cursor.textOf(selector);
            var kind: node.TemplateRequirement.Kind = if (self.cursor.eat(.identifier) == null)
                .components
            else if (std.mem.eql(u8, selector_text, "components"))
                .components
            else if (std.mem.eql(u8, selector_text, "discardable"))
                .discardable
            else if (std.mem.eql(u8, selector_text, "supertraits"))
                .derived_supertraits
            else if (std.mem.eql(u8, selector_text, "target"))
                .target
            else if (std.mem.eql(u8, selector_text, "project"))
                .project
            else if (std.mem.eql(u8, selector_text, "implementation"))
                .signature_only
            else if (std.mem.eql(u8, selector_text, "parameters"))
                .packed_parameters
            else blk: {
                try self.reportAt(.s_name, selector, "expected `components`, `supertraits`, or `target`", "a template requirement names structural evidence");
                break :blk .components;
            };

            var bounds = node.BoundRange.empty;
            var target_shape: node.TemplateRequirement.TargetShape = .struct_;
            var fallback: TokenId = .none;
            var projection: TokenId = .none;
            var excluded_leading: ?node.Convention = null;
            if (self.cursor.eat(.colon) != null) switch (kind) {
                .components => {
                    const bound_start = self.builder.boundMark();
                    if (self.atTemplateRequirementBoundary()) {
                        try self.reportAt(.s_name, self.cursor.current(), "expected a name", "a bound names a universe or a trait");
                    } else {
                        bounds = try self.parseBoundList(bound_start);
                    }
                },
                .project => projection = try self.expectName(.s_name, "expected a type name", "name a generic type for the projected signatures"),
                .signature_only => {
                    const mode = self.cursor.current();
                    if (self.cursor.eat(.identifier) == null or !std.mem.eql(u8, self.cursor.textOf(mode), "none")) {
                        try self.reportAt(.s_name, mode, "expected `none`", "a signature-only companion has no implementation parameter");
                    }
                },
                .packed_parameters, .packed_inputs => {
                    const mode = self.cursor.current();
                    const choice = self.cursor.textOf(mode);
                    if (self.cursor.eat(.identifier) == null) {
                        try self.reportAt(.s_name, mode, "expected a parameter selection", "use `packed`, `inputs` or `excluding_leading(convention)`");
                    } else if (std.mem.eql(u8, choice, "inputs")) {
                        kind = .packed_inputs;
                    } else if (std.mem.eql(u8, choice, "excluding_leading")) {
                        kind = .packed_inputs;
                        if (self.cursor.eat(.l_paren) == null) {
                            try self.reportAt(.s_bracket, self.cursor.current(), "expected `(`", "enclose the leading convention in parentheses");
                        }
                        excluded_leading = switch (self.cursor.peek()) {
                            .keyword_read => .read,
                            .keyword_inout => .inout,
                            .keyword_sink => .sink,
                            else => null,
                        };
                        if (excluded_leading != null) {
                            _ = self.cursor.advance();
                        } else {
                            try self.reportAt(.s_name, self.cursor.current(), "expected a parameter convention", "choose `read`, `inout` or `sink`");
                        }
                        if (self.cursor.eat(.r_paren) == null) {
                            try self.reportAt(.s_bracket, self.cursor.current(), "expected `)`", "the leading convention ends here");
                        }
                    } else if (!std.mem.eql(u8, choice, "packed")) {
                        try self.reportAt(.s_name, mode, "expected a parameter selection", "use `packed`, `inputs` or `excluding_leading(convention)`");
                    }
                },
                .discardable => fallback = try self.expectName(.s_name, "expected a fallback function", "name a function for discardable components"),
                .target => {
                    const shape = self.cursor.current();
                    if (self.cursor.eat(.keyword_struct) != null) {
                        target_shape = .struct_;
                    } else if (self.cursor.eat(.keyword_enum) != null) {
                        target_shape = .enum_;
                    } else if (self.cursor.eat(.keyword_trait) != null) {
                        target_shape = .trait_;
                    } else if (self.cursor.at(.identifier) and std.mem.eql(u8, self.cursor.textOf(shape), token.contextual_words.declared_type)) {
                        _ = self.cursor.advance();
                        target_shape = .newtype;
                    } else {
                        try self.reportAt(.s_name, shape, "expected `struct`, `enum`, or `type`", "a target requirement names a declaration kind");
                    }
                },
                .derived_supertraits => {
                    const derived = self.cursor.current();
                    if (self.cursor.eat(.identifier) == null or
                        !std.mem.eql(u8, self.cursor.textOf(derived), "derived"))
                    {
                        try self.reportAt(.s_name, derived, "expected `derived`", "a structural-supertrait requirement asks for derived evidence");
                    }
                },
            } else {
                try self.reportAt(.s_entry, self.cursor.current(), "expected `:`", "a template requirement names the structural evidence it needs");
                while (!self.cursor.atEnd() and !self.cursor.at(.comma) and
                    !self.cursor.at(.l_brace) and !self.cursor.at(.r_brace) and
                    !self.atTemplateRequirementBoundary())
                {
                    _ = self.cursor.advance();
                }
            }
            try self.builder.addTemplateRequirement(.{
                .kind = kind,
                .reflect = reflect,
                .selector = selector,
                .bounds = bounds,
                .target_shape = target_shape,
                .fallback = fallback,
                .projection = projection,
                .excluded_leading = excluded_leading,
            });

            if (self.cursor.eat(.comma) == null) break;
        }

        return .{ .start = start, .end = self.builder.templateRequirementMark() };
    }

    /// A parameter list. Every parameter is annotated, and a trailing `read`
    /// parameter may carry a default -- checked and recorded here rather than
    /// left for a later pass, since both rules are about the shape of this
    /// list and nothing past it needs to see a violation to react to it.
    const ParamDelimiter = enum { parens, pipes };
    const ParamTypes = enum { required, optional };
    /// What owns the list, which decides whether a parameter may take its
    /// argument apart: a pattern binds where a body begins, and a callable
    /// type has no body.
    const ParamSite = enum { declaration, signature, callable_type };

    fn parseParams(self: *Parser, site: ParamSite) !node.ParamRange {
        return self.parseParameterRun(.parens, .required, site);
    }

    fn parseParameterRun(self: *Parser, delimiter: ParamDelimiter, annotations: ParamTypes, site: ParamSite) !node.ParamRange {
        const open: Tag = if (delimiter == .parens) .l_paren else .pipe;
        const close: Tag = if (delimiter == .parens) .r_paren else .pipe;
        if (self.cursor.eat(open) == null) {
            try self.reportAt(
                if (delimiter == .pipes) .s_lambda else .s_params,
                self.cursor.current(),
                if (delimiter == .pipes) "expected `|`" else "expected `(`",
                if (delimiter == .pipes) "a lambda declares its parameters between pipes" else "a function declares its parameters",
            );
            const start = self.builder.paramMark();
            return .{ .start = start, .end = start };
        }

        var parsed: std.ArrayList(node.Param) = .empty;
        defer parsed.deinit(self.gpa);

        // The `=` of the most recently defaulted parameter, so a parameter
        // with none can point back at what obligated it: [S-Default]'s suffix
        // rule is about the pair, and the earlier token is the one a reader
        // needs to see to understand why the later parameter is a problem.
        var last_default: ?TokenId = null;
        // Whether a parameter ended in a refused token that took its line.
        var took_a_line = false;

        while (!self.cursor.atEnd() and !self.cursor.at(close)) {
            const before = self.cursor.current();

            // A token the lexer refused where a parameter begins was reported
            // there, and stands for no parameter: a line holding only one
            // goes on to the next.
            if (self.cursor.at(.invalid)) {
                while (self.cursor.at(.invalid)) _ = self.cursor.advance();
                if (self.cursor.atEnd() or self.cursor.at(close)) break;
                if (self.afterARefusedTokenEndingItsLine()) {
                    took_a_line = true;
                    if (!self.listGoesOnPastARefusedLineEnd()) break;
                    continue;
                }
            }

            const annotation_start: u32 = @intCast(self.builder.annotations.items.len);
            if (site == .signature) {
                while (self.atSiteAnnotation()) try self.parseSiteAnnotation();
            }
            const annotation_end: u32 = @intCast(self.builder.annotations.items.len);
            const convention: node.Convention = if (self.cursor.eat(.keyword_inout) != null)
                .inout
            else if (self.cursor.eat(.keyword_sink) != null)
                .sink
            else blk: {
                _ = self.cursor.eat(.keyword_read);
                break :blk .read;
            };

            const head = try self.parseParameterHead(delimiter, site);
            const pname = head.name;
            const pattern = head.pattern;
            const argument = head.argument;
            var recovered = head.recovered;
            // Nothing that names a parameter is here, so there is no
            // parameter: the reported token is not taken as its name.
            if (delimiter == .pipes and !head.named and !self.cursor.at(.colon) and !self.cursor.at(.equal)) break;

            var written: node.TypeRef = .{ .name = .none };
            if (self.cursor.eat(.colon) != null) {
                written = try self.parseWrittenType();
            } else if (annotations == .required) {
                try self.reportAt(.s_params, self.cursor.current(), "expected `:`", "a parameter is always annotated");
                recovered = true;
            }

            const type_end = if (written.wasWritten()) self.cursor.previousToken() else TokenId.none;
            var default: ExprId = ExprId.none;
            const eq = self.cursor.current();
            if (self.cursor.eat(.equal) != null) {
                const outer_default = self.lambda_default_lists;
                self.lambda_default_lists = if (delimiter == .pipes) self.lists else null;
                defer self.lambda_default_lists = outer_default;
                // A callable type's default is read by every reading of a
                // bracket around the type, as an array's length is.
                default = if (self.atCallerLocation()) blk: {
                    const word = self.cursor.advance();
                    break :blk try self.builder.addLiteral(.caller_location, word, self.rangeFrom(word));
                } else switch (site) {
                    .callable_type => try self.parseTypeExpression(),
                    .declaration, .signature => try self.parseFull(),
                };
                if (convention == .inout) {
                    try self.reportAt(
                        .s_default,
                        eq,
                        "only a `read` or `sink` parameter may carry a default",
                        "this parameter is `inout`",
                    );
                }
                last_default = eq;
            } else if (last_default) |at| {
                try self.reportAt(
                    .s_default,
                    at,
                    "defaulted parameters form a suffix",
                    "a parameter after this one has no default",
                );
                // Cleared rather than left set: the gap between the default
                // and this parameter has been reported once, and every
                // undefaulted parameter after this one is the same gap, not
                // a new one.
                last_default = null;
            }

            try parsed.append(self.gpa, .{
                .name = pname,
                .pattern = pattern,
                .argument = argument,
                .type_end = type_end,
                .annotations = if (annotation_start == annotation_end) .empty else .{ .start = annotation_start, .end = annotation_end },
                .written = written,
                .convention = convention,
                .default = default,
                .recovered = recovered,
            });
            self.stepOverRefusedTokens();
            if (self.cursor.eat(.comma) == null) {
                if (!self.afterARefusedTokenEndingItsLine()) break;
                took_a_line = true;
                if (!self.listGoesOnPastARefusedLineEnd()) break;
            }

            // Recovery that consumes nothing would loop forever, the same way
            // a statement sequence would.
            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        if (self.cursor.eat(close) == null and !self.closerMayHaveBeenTaken(took_a_line)) {
            try self.reportAt(
                if (delimiter == .pipes) .s_lambda else .s_params,
                self.cursor.current(),
                if (delimiter == .pipes) "expected `|`" else "expected `)`",
                if (delimiter == .pipes) "this lambda parameter list is never closed" else "this parameter list is never closed",
            );
        }
        const start = self.builder.paramMark();
        for (parsed.items) |param| try self.builder.addParam(param);
        return .{ .start = start, .end = self.builder.paramMark() };
    }

    /// What a parameter is written as before its `:`.
    const ParamHead = struct {
        name: TokenId,
        pattern: ExprId = .none,
        argument: ExprId = .none,
        recovered: bool = false,
        /// False when no name stands where one was expected.
        named: bool = true,
    };

    /// A parameter's name, or its label and the pattern after it, or for a
    /// lambda a pattern alone.
    ///
    /// The one place a parameter's head is read, for a declaration's list and
    /// a lambda's alike. Whether a name before `(` or `{` is a label or the
    /// type a pattern takes apart is decided by its case, as it is inside
    /// every pattern: a capitalised name opens a struct or newtype pattern.
    fn parseParameterHead(self: *Parser, delimiter: ParamDelimiter, site: ParamSite) !ParamHead {
        const at = self.cursor.current();
        if (delimiter == .parens and site != .callable_type and self.atCapitalisedLabel()) {
            // `Entry (a, b)`: a newtype pattern is written against its
            // bracket, so a capitalised name set apart from one is a label in
            // a type's case. Read as the label it stands for, which [N-Case]
            // reports, so the pattern is checked against the parameter's type
            // and binds as written.
            const name = self.cursor.advance();
            const pattern_at = self.cursor.current();
            const pattern = try self.descendIntoPattern(parseDestructuringPattern);
            return .{ .name = name, .pattern = pattern, .argument = try self.patternArgument(pattern_at) };
        }
        if (self.atParameterPattern()) {
            // A pattern with no label names nothing, so its parameter stands
            // at the bracket that opens it, a token no rule about names reads:
            // `Point { x }`'s head names the type, not the parameter.
            const unnamed = if (self.cursor.at(.identifier)) self.cursor.ahead(1) orelse at else at;
            const pattern = try self.descendIntoPattern(parseDestructuringPattern);
            if (delimiter == .pipes) return .{ .name = unnamed, .pattern = pattern, .argument = try self.patternArgument(at) };
            if (site == .callable_type) {
                try self.reportAt(.s_params, at, "a callable type's parameter is a name", "a type has no body for a pattern to bind in");
                return .{ .name = unnamed, .recovered = true };
            }
            // Read as written apart from the label, so its binders are
            // declared and the body reports only its own mistakes. Reported
            // once the declaration's body is read: without one, a pattern is
            // refused for that instead, and the label would not help.
            return .{ .name = unnamed, .pattern = pattern, .argument = try self.patternArgument(at) };
        }

        const name = try self.expectName(.s_params, "expected a parameter name", "a parameter is a name and a type");
        if (name == .none) return .{ .name = at, .named = false };
        if (self.cursor.tags[name.index()] != .identifier) return .{ .name = name };

        if (self.atParameterPattern()) {
            const pattern_at = self.cursor.current();
            const pattern = try self.descendIntoPattern(parseDestructuringPattern);
            if (site == .callable_type) {
                try self.reportAt(.s_params, pattern_at, "a callable type's parameter is a name", "a type has no body for a pattern to bind in");
                return .{ .name = name };
            }
            if (std.mem.eql(u8, self.cursor.textOf(name), "self")) {
                try self.reportAt(.s_params, pattern_at, "the receiver `self` takes no pattern", "take `self` apart in the body with `let`");
                return .{ .name = name };
            }
            return .{ .name = name, .pattern = pattern, .argument = try self.patternArgument(pattern_at) };
        }

        // `entry e: T`: a second name, which a parameter does not have.
        if (self.cursor.at(.identifier) and switch (self.cursor.peekAt(1)) {
            .colon, .comma, .r_paren, .pipe, .equal => true,
            else => false,
        }) {
            const second = self.cursor.advance();
            try self.sink.add(.{
                .severity = .err,
                .code = .s_params,
                .message = "a parameter's label is its name",
                .labels = try self.sink.arena.dupe(Label, &.{.{
                    .file = self.file,
                    .span = self.cursor.spanAt(second),
                    .message = "a second name declares nothing",
                }}),
                .notes = try self.sink.arena.dupe([]const u8, &.{
                    try std.fmt.allocPrint(self.sink.arena, "write `{s}: …` to name the parameter once", .{self.cursor.textOf(name)}),
                }),
            });
        }
        return .{ .name = name };
    }

    /// Reports each pattern in a list whose owner has no body for it to bind
    /// in, and reads the parameter whole under its label. One with no label
    /// is no parameter a call could name, so it is read as recovered.
    fn refuseParameterPatterns(self: *Parser, range: node.ParamRange, message: []const u8, label: []const u8) !void {
        for (self.builder.params.items[range.start..range.end]) |*p| {
            if (p.pattern == ExprId.none) continue;
            try self.reportAt(.s_params, self.builder.exprStart(p.pattern), message, label);
            if (self.cursor.tags[p.name.index()] != .identifier) p.recovered = true;
            p.pattern = .none;
            p.argument = .none;
        }
    }

    /// Reports each pattern in a declaration's list written with no label,
    /// once the declaration is known to have a body for it to bind in.
    fn refuseUnlabelledPatterns(self: *Parser, range: node.ParamRange) !void {
        for (self.builder.params.items[range.start..range.end]) |p| {
            if (p.pattern == ExprId.none or self.cursor.tags[p.name.index()] == .identifier) continue;
            const start = self.builder.exprStart(p.pattern);
            try self.sink.add(.{
                .severity = .err,
                .code = .s_params,
                .message = "a function's pattern parameter needs a label",
                .labels = try self.sink.arena.dupe(Label, &.{.{
                    .file = self.file,
                    .span = self.cursor.spanAt(start),
                    .message = "a call names this parameter by its label",
                }}),
                .notes = try self.sink.arena.dupe([]const u8, &.{try self.labelHelp(start, self.builder.exprEnd(p.pattern))}),
            });
        }
    }

    /// Whether a capitalised name stands here set apart from the `(` after
    /// it, which a newtype pattern never is.
    fn atCapitalisedLabel(self: *const Parser) bool {
        if (!self.cursor.at(.identifier) or self.cursor.peekAt(1) != .l_paren) return false;
        const name = self.cursor.current();
        const text = self.cursor.textOf(name);
        if (name_case.of(text) != .capital) return false;
        const bracket = self.cursor.ahead(1) orelse return false;
        return self.cursor.spanAt(bracket).start > self.cursor.spanAt(name).end;
    }

    /// Whether a parameter's pattern begins here: a tuple, an inferred struct,
    /// or a capitalised name opening a struct or newtype pattern.
    fn atParameterPattern(self: *const Parser) bool {
        if (self.cursor.at(.l_paren) or self.cursor.at(.l_brace)) return true;
        if (!self.cursor.at(.identifier)) return false;
        const text = self.cursor.textOf(self.cursor.current());
        if (name_case.of(text) != .capital) return false;
        return switch (self.cursor.peekAt(1)) {
            .l_paren, .l_brace => true,
            else => false,
        };
    }

    /// The `param_argument` standing for what a pattern parameter takes
    /// apart, at the pattern's first token.
    fn patternArgument(self: *Parser, at: TokenId) !ExprId {
        return self.builder.addLiteral(.param_argument, at, .{ .start = at, .end = TokenId.at(at.index() + 1) });
    }

    /// The help for a declaration parameter written as a pattern alone: the
    /// same parameter with a label, quoting the pattern where it is short.
    fn labelHelp(self: *Parser, start: TokenId, end: TokenId) ![]const u8 {
        const first = self.cursor.spanAt(start);
        if (end.index() <= start.index()) return "write the label a call uses before the pattern, as in `entry (first, second)`";
        const last = self.cursor.spanAt(TokenId.at(end.index() - 1));
        if (last.end <= first.start) return "write the label a call uses before the pattern, as in `entry (first, second)`";
        const text = self.cursor.source[first.start..last.end];
        if (text.len <= 40 and std.mem.indexOfScalar(u8, text, '\n') == null)
            return std.fmt.allocPrint(self.sink.arena, "write the label a call uses before the pattern: `entry {s}`", .{text});
        return "write the label a call uses before the pattern, as in `entry (first, second)`";
    }

    test parseParameterRun {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "t.lin", .text = "fn main() -> UInt8 { |sink (i, x), n: UInt8| i }\n" ++
            "fn plain() -> UInt8 { |(a, b)| a }" };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expectEqual(@as(u32, 0), sink.error_count);

        const piped = ast.lambda(ast.blockOf(ast.declBody(node.DeclId.at(0))).tail);
        try testing.expectEqual(@as(usize, 2), piped.params.len);
        try testing.expect(piped.params[0].pattern != ExprId.none);
        try testing.expectEqual(Expr.Tag.tuple_pattern, ast.exprTag(piped.params[0].pattern));
        try testing.expectEqual(@as(usize, 2), ast.call(piped.params[0].pattern).args.len);
        try testing.expectEqual(Tag.l_paren, ast.tokenTag(piped.params[0].name));
        try testing.expectEqual(node.Convention.sink, piped.params[0].convention);
        try testing.expectEqual(Expr.Tag.param_argument, ast.exprTag(piped.params[0].argument));
        try testing.expectEqual(ExprId.none, piped.params[1].pattern);
        try testing.expectEqual(ExprId.none, piped.params[1].argument);
        try testing.expect(piped.params[1].name != TokenId.none);

        const defaulted = ast.lambda(ast.blockOf(ast.declBody(node.DeclId.at(1))).tail);
        try testing.expectEqual(node.Convention.read, defaulted.params[0].convention);
        try testing.expect(defaulted.params[0].pattern != ExprId.none);
    }

    test "a walk over every expression meets a pattern parameter's argument once, and every name reference has an identifier" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "t.lin", .text = "fn main() -> UInt8 { |sink (i, x), n: UInt8| i + n }" };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expectEqual(@as(u32, 0), sink.error_count);

        const lambda = ast.lambda(ast.blockOf(ast.declBody(node.DeclId.at(0))).tail);
        var arguments: usize = 0;
        for (0..ast.exprCount()) |index| {
            const id = ExprId.at(@intCast(index));
            switch (ast.exprTag(id)) {
                .param_argument => {
                    arguments += 1;
                    try testing.expectEqual(lambda.params[0].argument, id);
                    try testing.expectEqual(Tag.l_paren, ast.tokenTag(ast.exprMain(id)));
                    try testing.expect(ast.refersToBinding(id));
                },
                .name_ref => try testing.expectEqual(Tag.identifier, ast.tokenTag(ast.exprMain(id))),
                else => {},
            }
        }
        try testing.expectEqual(@as(usize, 1), arguments);
    }

    test "a declaration parameter is a name, and the refusal recovers at its colon" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const codes = try codesOf(gpa, "fn f((a, b): (UInt8, UInt8), c: UInt8) -> UInt8 { c }");
        try testing.expectEqual(@as(usize, 1), codes.len);
        try testing.expectEqual(@as(?Code, .s_params), codes[0]);
    }

    fn parseLambda(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        var invocation_token = TokenId.none;
        const invocation: node.Convention = switch (self.cursor.peek()) {
            .keyword_read, .keyword_inout, .keyword_sink => blk: {
                invocation_token = self.cursor.advance();
                break :blk switch (self.cursor.tags[invocation_token.index()]) {
                    .keyword_inout => .inout,
                    .keyword_sink => .sink,
                    else => .read,
                };
            },
            else => .read,
        };
        var captures: std.ArrayList(node.Capture) = .empty;
        defer captures.deinit(self.gpa);
        const capture_open = self.cursor.eat(.l_bracket) orelse TokenId.none;
        if (invocation_token != .none and capture_open == .none)
            try self.reportAt(.s_lambda, self.cursor.current(), "expected a capture list after the invocation mode", "write `[]` for an empty capture list");
        var capture_close = TokenId.none;
        if (capture_open != .none) {
            while (!self.cursor.atEnd() and !self.cursor.at(.r_bracket) and !self.cursor.at(.pipe) and !self.cursor.at(.pipe_pipe)) {
                var convention_token = TokenId.none;
                const convention: node.Convention = switch (self.cursor.peek()) {
                    .keyword_read, .keyword_sink, .keyword_inout => blk: {
                        convention_token = self.cursor.advance();
                        break :blk switch (self.cursor.tags[convention_token.index()]) {
                            .keyword_sink => .sink,
                            .keyword_inout => .inout,
                            else => .read,
                        };
                    },
                    else => .read,
                };
                const name = try self.expectName(.s_lambda, "expected a capture name", "a capture declares an alias for its source");
                if (name == .none) break;
                const equals = self.cursor.eat(.equal) orelse TokenId.none;
                // A shorthand capture names its source by its own name. A
                // keyword taken in a name's place names nothing, so its
                // source is an error node rather than a reference to a
                // binding no program can declare.
                const source = if (equals != .none)
                    try self.parseFull()
                else if (self.cursor.tags[name.index()] == .identifier)
                    try self.builder.addLiteral(.name_ref, name, self.rangeFrom(name))
                else
                    try self.builder.addLiteral(.err, name, self.rangeFrom(name));
                try captures.append(self.gpa, .{ .name = name, .source = source, .convention = convention, .convention_token = convention_token, .equals = equals });
                if (self.cursor.eat(.comma) == null) break;
            }
            capture_close = self.cursor.eat(.r_bracket) orelse TokenId.none;
            if (capture_close == .none) try self.reportAt(.s_lambda, self.cursor.current(), "expected `]`", "this capture list is never closed");
        }
        const open = self.cursor.current();

        var params: node.ParamRange = undefined;
        var close = open;
        if (self.cursor.at(.pipe_pipe)) {
            _ = self.cursor.advance();
            const mark = self.builder.paramMark();
            params = .{ .start = mark, .end = mark };
        } else {
            if (!self.cursor.at(.pipe)) {
                try self.reportAt(.s_lambda, open, "expected `|`", "a lambda opens its parameter list with `|`");
                return self.errExpr(start);
            }
            params = try self.parseParameterRun(.pipes, .optional, .declaration);
            close = self.cursor.previousToken();
        }

        const result_arrow = self.cursor.eat(.arrow) orelse TokenId.none;
        var result: node.TypeRef = .{ .name = .none };
        var contracts: node.ContractRange = .{};
        if (result_arrow != .none) {
            // Without `where` after it, removing `-> ()` leaves the lambda's
            // result to its body; with one, the `->` stays to introduce it.
            if (!try self.refuseWrittenUnit(result_arrow, omitted_unit_label, remove_written_unit, "remove `()`; the `->` stays before `where`")) switch (self.cursor.peek()) {
                .keyword_where => {},
                else => result = try self.parseWrittenType(),
            };
            contracts = try self.parseContracts();
            // The body has not started, so this comma ends the lambda's
            // contract list rather than an enclosing argument or parameter.
            self.consumePendingContractComma();
        }
        if (self.cursor.atEnd() or self.cursor.at(.semicolon) or self.cursor.at(.r_brace)) {
            try self.reportAt(.s_lambda, self.cursor.current(), "expected a lambda body", "a lambda is followed by an expression or block");
            const body = try self.builder.addLiteral(.err, self.cursor.current(), self.rangeFrom(self.cursor.current()));
            return self.builder.addLambda(open, close, invocation_token, invocation, captures.items, capture_open, capture_close, self.rangeFrom(start), params, contracts, result, result_arrow, body);
        }
        // The body is no longer inside the parameter list, so a jump in it
        // may carry a lambda again.
        const outer_default = self.lambda_default_lists;
        self.lambda_default_lists = null;
        defer self.lambda_default_lists = outer_default;
        const body = if (self.cursor.at(.l_brace))
            try self.parseBraced("this lambda body is never closed")
        else
            try self.parseFull();
        return self.builder.addLambda(open, close, invocation_token, invocation, captures.items, capture_open, capture_close, self.rangeFrom(start), params, contracts, result, result_arrow, body);
    }

    /// Whether a statement beginning with this token is a construct that ends
    /// in a block, and so ends the statement with it.
    ///
    /// Listed rather than inferred from the parsed expression: the decision is
    /// whether to keep parsing, and by the time there is an expression to
    /// classify the operator has already been consumed.
    fn opensWithABlock(tag: Tag) bool {
        return switch (tag) {
            .keyword_while, .keyword_for, .keyword_loop, .keyword_if, .keyword_match, .l_brace => true,
            else => false,
        };
    }

    /// The statements of a block, from `start` -- the `{` the caller consumed.
    ///
    /// The range begins at the brace and is closed past its partner by
    /// `parseBraced`, so a block's extent is the text a reader would select.
    /// A block whose extent excluded its own braces read as its contents,
    /// which is not a block: a rewrite that moved one dropped them.
    fn parseBody(self: *Parser, start: TokenId, terminator: Tag) !ExprId {
        const outer_default = self.lambda_default_lists;
        self.lambda_default_lists = null;
        defer self.lambda_default_lists = outer_default;
        // A block's statements are in no list, whatever holds the block.
        const outer_lists = self.lists;
        self.lists = 0;
        defer self.lists = outer_lists;
        const seq = try self.parseSequence(start, terminator);
        defer self.gpa.free(seq.stmts);

        const blk = try self.builder.addBlock(seq.stmts, seq.tail);
        return self.builder.addBlockExpr(start, self.rangeFrom(start), blk);
    }

    /// `{ ... }` as an expression: a function's body, an `if` arm, a `match`
    /// arm. One place, so a block's extent cannot differ by where it appears.
    fn parseBraced(self: *Parser, unclosed: []const u8) std.mem.Allocator.Error!ExprId {
        const open = self.cursor.current();
        if (self.cursor.eat(.l_brace) == null) {
            try self.reportAt(.s_brace, open, "expected `{`", unclosed);
            // The missing brace is the mistake, so what stands where the block
            // belongs is skipped without a second report.
            return self.skipMalformed(open);
        }

        const body = try self.parseBody(open, .r_brace);
        if (self.cursor.eat(.r_brace) == null) {
            try self.reportAt(.s_brace, open, "unclosed `{`", unclosed);
        }
        self.builder.endExpr(body, self.cursor.current());
        return body;
    }

    const Sequence = struct { stmts: []StmtId, tail: ExprId };

    /// Statements until `terminator`, then an optional trailing expression.
    /// The one place a statement sequence is parsed, so block and program
    /// recovery cannot drift apart.
    fn parseSequence(self: *Parser, open: TokenId, terminator: Tag) !Sequence {
        var stmts: std.ArrayList(StmtId) = .empty;
        errdefer stmts.deinit(self.gpa);

        var tail: ExprId = .none;

        const holding = self.statement;
        defer self.statement = holding;
        self.statement.open = open;

        while (!self.cursor.atEnd() and !self.cursor.at(terminator)) {
            const start = self.cursor.current();
            const indent = self.cursor.lineIndent(start);
            self.statement = .{
                .start = start,
                .indent = indent orelse self.statement.indent,
                .open = open,
                .begins_line = indent != null,
            };
            if (self.cursor.at(.keyword_let) or self.cursor.at(.keyword_var)) {
                try self.parseLet(&stmts, .none);
                continue;
            }
            if (self.cursor.at(.keyword_defer)) {
                try self.parseDefer(&stmts);
                continue;
            }
            // Anything else is an expression. It is the trailing one where the
            // block ends after it, and a statement otherwise -- which is what
            // lets a conditional be used for its effect and be followed by
            // more.
            const before = self.cursor.current();

            // A construct that ends in a block ends the statement with it.
            // `while c { } -(6)` is a loop and then an expression: reading the
            // `-` as subtraction makes the two one operation, which parses,
            // takes a loop's `()` as an operand, and reports a type error
            // several lines from what caused it. The same reasoning stops a
            // `(` after one being read as a call.
            const e = if (opensWithABlock(self.cursor.peek()))
                try self.parseUnary()
            else
                try self.parseFull();
            const separated = self.cursor.eat(.semicolon) != null;

            if (self.cursor.atEnd() or self.cursor.at(terminator)) {
                tail = e;
                break;
            }
            try self.endStatement(separated, e, "this statement ends here");

            // A recovery that consumes nothing would otherwise repeat forever:
            // the parser never fails, so a token it cannot use has to be
            // stepped over by whoever is looping.
            if (self.cursor.current() == before) {
                _ = self.cursor.advance();
                continue;
            }

            try stmts.append(self.gpa, try self.builder.addExprStmt(e));
        }

        return .{ .stmts = try stmts.toOwnedSlice(self.gpa), .tail = tail };
    }

    /// Whether what has been parsed is complete and a newline follows it.
    ///
    /// This is the whole of the rule that a newline ends a statement, an
    /// expression or a skipped malformed region, stated by `Tag.lineBreakEnds`.
    /// It looks at the token before the break, and at the line after it only
    /// to ask whether it opens with a `.` and a lowercase name: such a line
    /// selects an operation or a field of the value above, and no statement
    /// begins that way, so it continues the expression -- `numbers` /
    /// `.filter(p)` / `.fold(0, add)` is one chain.
    fn finishedAtALineBreak(self: *const Parser) bool {
        if (!self.cursor.precededByNewline()) return false;
        const next = self.cursor.ahead(1);
        const second: Tag = if (next) |n| self.cursor.tags[n.index()] else .eof;
        const second_text = if (next) |n| self.cursor.textOf(n) else "";
        return Tag.lineBreakEnds(self.cursor.previousTag(), self.cursor.peek(), second, second_text);
    }

    /// Whether a line break ends what the line above holds where no line
    /// below can continue it: the path of a declaration or a written type,
    /// or a skipped malformed region. A path is not an expression: a
    /// declaration's line holds its whole path, so a line opening with `.`
    /// below one never continues it, whatever case the name after the dot
    /// has, and a re-export does not reach down a line for the name it
    /// exports. A malformed region selects nothing; a selection on the next
    /// line belongs to the expression the region stands in.
    fn regionEndsAtALineBreak(self: *const Parser) bool {
        return self.cursor.precededByNewline() and self.cursor.previousTag().endsAStatement();
    }

    /// Whether the token before the cursor is one the lexer refused and the
    /// last on its line.
    ///
    /// A refused token that ends a line may hold whatever the line ended
    /// with: an unclosed literal runs to the line's end, over the comma
    /// after an argument, an element or an arm, or over the bracket that
    /// closes the list, and a byte no token begins stands where one of them
    /// may have been meant. A list that reads one and then finds no
    /// separator or no closer cannot tell which was written, so it reports
    /// neither as missing: it reads on where the next line can continue the
    /// list, and ends where it cannot.
    fn afterARefusedTokenEndingItsLine(self: *const Parser) bool {
        return self.cursor.previousTag() == .invalid and (self.finishedAtALineBreak() or self.cursor.atEnd());
    }

    /// Steps over the tokens the lexer refused that follow on the cursor's
    /// line. The lexer reported each, and none stands for anything a
    /// production could read.
    fn stepOverRefusedTokens(self: *Parser) void {
        while (self.cursor.at(.invalid) and !self.cursor.precededByNewline()) _ = self.cursor.advance();
    }

    /// Whether a list goes on after an element with no comma behind it: the
    /// element ended in a refused token that ends its line, and the next
    /// line does not begin a statement or a declaration.
    fn listGoesOnPastARefusedLineEnd(self: *const Parser) bool {
        return self.afterARefusedTokenEndingItsLine() and !self.atStatementOrDeclaration();
    }

    /// Whether the cursor is at what only a statement or a declaration
    /// begins with: a statement's boundary, a declaration, a `defer`, or a
    /// construct that ends in a block. The predicates the statement and
    /// declaration readers dispatch on, so what ends a list cut short by a
    /// refused token cannot drift from what begins the next statement.
    fn atStatementOrDeclaration(self: *const Parser) bool {
        if (self.atStatementTokenBoundary() or self.atDeclaration() or self.cursor.at(.keyword_defer)) return true;
        return !self.cursor.at(.l_brace) and opensWithABlock(self.cursor.peek());
    }

    /// Whether a list that is not closed here may have been closed on a line
    /// a refused token took: it ends right after such a line, or it read on
    /// past one (`went_on`) and stops where a statement or a declaration
    /// begins a line. A list that stops anywhere else is missing its closer.
    fn closerMayHaveBeenTaken(self: *const Parser, went_on: bool) bool {
        if (self.afterARefusedTokenEndingItsLine()) return true;
        return went_on and (self.cursor.precededByNewline() or self.cursor.atEnd()) and self.atStatementOrDeclaration();
    }

    /// Whether `tag` is written between the cursor and the end of its line.
    fn restOfLineHolds(self: *const Parser, tag: Tag) bool {
        var c = self.cursor;
        var first = true;
        while (!c.atEnd()) : (_ = c.advance()) {
            if (!first and c.precededByNewline()) return false;
            if (c.peek() == tag) return true;
            first = false;
        }
        return false;
    }

    /// Tokens that may legitimately terminate an expression. An `err` node
    /// ends at the nearest one, which is what makes "recover at the smallest
    /// production whose end can be identified" mechanical rather than a
    /// judgement at each call site.
    fn inExprFollow(tag: Tag) bool {
        return switch (tag) {
            // The text after an interpolated expression ends it as well.
            .semicolon, .r_paren, .r_brace, .pipe, .str_mid, .str_close, .eof => true,
            else => false,
        };
    }

    /// Whether the cursor is at `true` or `false`, which are keywords and
    /// literals both: a pattern compares them as it compares a number.
    fn atBoolLiteral(self: *const Parser) bool {
        return self.cursor.at(.keyword_true) or self.cursor.at(.keyword_false);
    }

    /// Whether a token can begin a match arm's pattern. One list, because two
    /// gates read it and a copy each is how the lists drift.
    fn startsArmPattern(tag: Tag) bool {
        return switch (tag) {
            .identifier, .keyword_reflect, .int_literal, .string_literal, .minus, .l_paren => true,
            .keyword_true, .keyword_false => true,
            else => false,
        };
    }

    /// Whether an arm's pattern begins here. `(` begins a tuple pattern
    /// except as `()`, which the unit type's single value would make a test
    /// of nothing.
    fn atArmPattern(self: *const Parser) bool {
        if (self.cursor.at(.l_paren) and self.cursor.peekAt(1) == .r_paren) return false;
        return startsArmPattern(self.cursor.peek());
    }

    /// Reads a pattern one level below the construct that holds it, which is
    /// a level of the tree [S-Nesting] bounds as an expression's is: every
    /// pass after the parser walks a pattern a frame per level. Past the limit
    /// the pattern is refused, stepped over, and stands as an error node.
    fn descendIntoPattern(
        self: *Parser,
        comptime readPattern: fn (*Parser) std.mem.Allocator.Error!ExprId,
    ) std.mem.Allocator.Error!ExprId {
        const at = self.cursor.current();
        if (self.atNestingLimit()) {
            try self.reportNesting(at, "this pattern nests too deeply");
            self.stepOverPattern();
            return self.builder.addLiteral(.err, at, self.rangeFrom(at));
        }
        self.depth += 1;
        self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;
        return readPattern(self);
    }

    /// Steps over the one pattern under the cursor: a name or a path, the
    /// type arguments after it, and the parenthesised or braced group it
    /// opens. What follows the pattern is left for the construct that holds
    /// it: the `=` of a `let`, the `in` of a `for`, the `|` that closes a
    /// closure's parameters, the `=>` of an arm, or the next part of an
    /// enclosing pattern. A group that is never closed, or that nests too
    /// deeply to measure, is stepped over to the closer of what encloses it.
    fn stepOverPattern(self: *Parser) void {
        const from = self.cursor.current();
        _ = self.cursor.eat(.dot);
        if (self.cursor.eat(.identifier) != null) {
            while (!self.cursor.precededByNewline() and self.cursor.at(.dot) and self.cursor.peekAt(1) == .identifier) {
                _ = self.cursor.advance();
                _ = self.cursor.advance();
            }
        }
        if (self.cursor.at(.l_bracket) and !self.stepOverGroup()) return;
        if (self.cursor.current() != from and self.cursor.precededByNewline()) return;
        if (self.cursor.at(.l_paren) or self.cursor.at(.l_brace)) {
            _ = self.stepOverGroup();
            return;
        }
        // A literal, or a token no pattern begins with, is one token.
        if (self.cursor.current() == from and !self.cursor.atEnd() and self.cursor.peek().nesting() == 0) {
            _ = self.cursor.advance();
        }
    }

    /// Steps over the balanced group the cursor opens, and says whether it
    /// closes. One that does not is stepped over to the closer of what
    /// encloses it.
    fn stepOverGroup(self: *Parser) bool {
        const end = self.delimiterEnd(self.cursor.current()) orelse {
            self.skipToEnclosingCloser();
            return false;
        };
        self.cursor.seek(@intCast(end.index() + 1));
        return true;
    }

    /// A pattern where a binder may stand: in a variant's or newtype's
    /// payload, in a tuple's component, or after a struct field's `:`.
    ///
    /// The production an arm's head uses, so a pattern reads one way at every
    /// depth, with two differences that follow from the position. A brace
    /// opens an inferred struct pattern, which an arm's head never begins
    /// with. A bare name is a name either way, and what it names is the
    /// checker's question: a lowercase one or `_` binds, a capitalised one is
    /// a variant ([N-Case]).
    ///
    /// A token no pattern begins with is reported where it stands and left for
    /// the enclosing list, whose separator or closer it may be. `()` is the
    /// exception: it is one mistake, so both of its tokens go with the report.
    fn parseSubPattern(self: *Parser) std.mem.Allocator.Error!ExprId {
        return self.descendIntoPattern(subPattern);
    }

    fn subPattern(self: *Parser) std.mem.Allocator.Error!ExprId {
        const at = self.cursor.current();
        if (self.cursor.at(.l_brace)) return self.parseStructPattern();
        // A keyword written where a binder belongs is a name that cannot be
        // one, which is the mistake to name rather than a missing pattern.
        // The part is an error node, so what checks the pattern takes it for
        // nothing rather than for a binder that matches everything. `true`
        // and `false` are literals, and patterns of their own.
        if (self.atKeywordName() and !self.atBoolLiteral()) {
            _ = try self.expectName(.s_match, "expected a name", "a pattern binds what its variant carries");
            return self.builder.addLiteral(.err, at, self.rangeFrom(at));
        }
        if (self.cursor.at(.keyword_reflect) or !self.atArmPattern()) {
            try self.reportNoPattern(at);
            // A token the lexer refused is the part, and is stepped over, so
            // what follows it is read as the next part.
            if (self.cursor.at(.invalid)) {
                _ = self.cursor.advance();
                return self.builder.addLiteral(.err, at, self.rangeFrom(at));
            }
            if (self.cursor.at(.l_paren) and self.cursor.peekAt(1) == .r_paren) {
                _ = self.cursor.advance();
                _ = self.cursor.advance();
            }
            return self.builder.addLiteral(.err, at, self.rangeFrom(at));
        }
        return self.parseArmPattern();
    }

    /// Where a statement may end, or the next one begin. Including the tokens
    /// that *start* a statement is what stops recovery from swallowing the
    /// statement after the broken one.
    fn atStatementBoundary(self: *const Parser) bool {
        return self.finishedAtALineBreak() or self.atStatementTokenBoundary();
    }

    /// Boundaries that remain meaningful before a production consumes a token.
    fn atStatementTokenBoundary(self: *const Parser) bool {
        return self.cursor.atEnd() or switch (self.cursor.peek()) {
            .semicolon, .keyword_let, .keyword_var, .r_brace, .keyword_fn => true,
            .keyword_break, .keyword_continue, .keyword_return => true,
            else => false,
        };
    }

    /// Takes the name a declaration or a binding introduces, and returns its
    /// token, or `.none` where no name is written.
    ///
    /// A reserved word on the same line is the usual reason a name is missing,
    /// so it is reported as the keyword it is and taken in the name's place:
    /// what follows parses as written instead of being reported again, and
    /// the declaration keeps a token with no name, as one missing its name
    /// does. `message` and `label` describe any other missing name.
    fn expectName(self: *Parser, code: Code, message: []const u8, label: []const u8) !TokenId {
        const at = self.cursor.current();
        if (self.cursor.eat(.identifier) != null) return at;
        if (self.atKeywordName()) {
            _ = self.cursor.advance();
            try self.sink.addError(
                code,
                self.file,
                self.cursor.spanAt(at),
                try std.fmt.allocPrint(self.sink.arena, "`{s}` is a keyword, and a keyword cannot be a name", .{self.cursor.textOf(at)}),
                "choose another name",
            );
            return at;
        }
        try self.reportAt(code, at, message, label);
        return .none;
    }

    /// Whether the current token is a reserved word standing where a name
    /// belongs: on the line that asked for the name, or at the start of a
    /// line and followed by what follows a field's or a variant's name.
    fn atKeywordName(self: *const Parser) bool {
        if (Tag.keywordFromLexeme(self.cursor.textOf(self.cursor.current())) == null) return false;
        if (!self.cursor.precededByNewline()) return true;
        return switch (self.cursor.peekAt(1)) {
            .colon, .comma, .l_paren => true,
            else => false,
        };
    }

    fn reportAt(
        self: *Parser,
        code: Code,
        at: TokenId,
        message: []const u8,
        label: []const u8,
    ) !void {
        // A refinement clause is written on the line its `where` opens, so a
        // token it demands past that line is not a token it is missing: the
        // break ended the declaration, and that is what is said -- once, and
        // at the token the clause did end after, whichever of the clause's
        // positions was the one to run out of line.
        if (self.clause) |*clause| {
            if (at != .none and at.index() >= clause.end) {
                if (clause.reported) return;
                clause.reported = true;
                return self.sink.addError(
                    .s_separator,
                    self.file,
                    self.cursor.spanAt(self.cursor.previousToken()),
                    "a line break ends this refinement clause",
                    "a refinement clause is written on the line `where` opens",
                );
            }
        }
        try self.sink.addError(code, self.file, self.cursor.spanAt(at), message, label);
    }

    /// Where a newline ended a statement and the next line opens with a token
    /// that could have continued it instead.
    ///
    /// `-`, `()` and `.` can: each begins a statement and each also continues
    /// an expression, so the line break is what decides between two readings
    /// that are both programs -- and only the author knows which was meant,
    /// which is why this is a note and not an error. Any other `(` is not
    /// noted: it opens the tail of every function returning a tuple, and a
    /// call split before an argument that is not Unit leaves a value nothing
    /// uses, which `[T-Discard]` refuses (`Tag.opensAContinuation`). A `.`
    /// can only before a name that is not capitalised: `.Ok(0)` and
    /// `.{ x = 1 }` select no operation or field, because those start with a
    /// lowercase letter. A line opening with `.` and a lowercase name
    /// continues an expression (`finishedAtALineBreak`), so it is noted only
    /// where the statement above ended anyway: after a declaration's path,
    /// which a line break always ends, and after an expression ending in a
    /// block, which takes no selection. The second is told to bind the value first, since ending
    /// the line with the `.` would not help.
    ///
    /// `{` is not among them. A named literal keeps its brace on the head's
    /// line, so a brace on the next line can only open a block. Noting it
    /// would fire on every ordinary one, and a note that is usually wrong is
    /// one nobody reads.
    ///
    /// It fires on the shape of the tokens rather than on the type of what
    /// they produce. A Unit value stands as a statement and a block's tail is
    /// its value, so a misread newline before `()`, or before `-` in a tail,
    /// leaves both halves legal, and no discarded value is reported to catch
    /// it.
    fn noteContinuation(self: *Parser) !void {
        if (!self.cursor.precededByNewline()) return;
        // A line ending in a token the lexer refused holds no expression the
        // next line could have continued: the refusal is the line's report.
        if (self.cursor.previousTag() == .invalid) return;
        const opening = self.cursor.peek();
        const next = self.cursor.ahead(1);
        const next_tag: token.Tag = if (next) |t| self.cursor.tags[t.index()] else .eof;
        const next_text = if (next) |t| self.cursor.textOf(t) else "";
        if (!opening.opensAContinuation(next_tag, next_text)) return;
        if (opening.continuesTheLine(next_tag, next_text) and self.cursor.previousTag() == .r_brace) {
            return self.sink.addNote(
                .s_continuation,
                self.file,
                self.cursor.spanAt(self.cursor.current()),
                "the next line selects from the value above, and an expression ending in a block takes no selection",
                "bind the value with `let`, then select from the binding",
            );
        }
        const message = switch (self.cursor.peek()) {
            .minus => "the next line begins with `-`, which could have continued the expression above",
            .l_paren => "the next line begins with `()`, which could have called the expression above",
            .dot => "the next line begins with `.`, which could have continued the expression above",
            // Reached only if a token joins the set without a message of its
            // own. Saying less is right; saying nothing would drop the note.
            else => "the next line begins with a token that could have continued the expression above",
        };
        try self.sink.addNote(
            .s_continuation,
            self.file,
            self.cursor.spanAt(self.cursor.current()),
            message,
            "end the previous line with it if that was meant",
        );
    }

    /// `S { f: p, ... }`: a struct taken apart.
    ///
    /// The one place a struct pattern's fields are read, so a destructuring
    /// `let` and a `match` arm cannot drift apart about what a field list is.
    /// `{ f }` is shorthand for `{ f: f }`; `{ f: _ }` discards.
    fn parseStructPattern(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        const of = if (self.cursor.at(.identifier)) blk: {
            const head = try self.builder.addLiteral(.name_ref, start, self.rangeFrom(start));
            _ = self.cursor.advance();
            break :blk head;
        } else ExprId.none;

        var items: std.ArrayList(ExprId) = .empty;
        defer items.deinit(self.gpa);

        if (self.cursor.eat(.l_brace) == null) {
            try self.reportAt(.s_brace, self.cursor.current(), "expected `{`", "a struct pattern lists its fields");
            return self.errExpr(start);
        }

        while (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
            const before = self.cursor.current();

            const field = self.cursor.current();
            if (self.cursor.eat(.identifier) == null) {
                try self.reportAt(.s_field, field, "expected a field name", "a struct pattern names every field");
                if (self.cursor.current() == before) _ = self.cursor.advance();
                continue;
            }
            try items.append(self.gpa, try self.builder.addLiteral(.name_ref, field, self.rangeFrom(field)));

            // `{ f }` binds the field to its own name, which is what a reader
            // writing one out would have written.
            if (self.cursor.eat(.colon) == null) {
                try items.append(self.gpa, try self.builder.addLiteral(.name_ref, field, self.rangeFrom(field)));
            } else {
                try items.append(self.gpa, try self.parseSubPattern());
            }

            if (self.cursor.eat(.comma) == null) break;
            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        if (self.cursor.eat(.r_brace) == null) {
            try self.reportAt(.s_brace, start, "expected `}`", "this struct pattern is never closed");
        }

        const e = try self.builder.addCall(start, self.rangeFrom(start), of, items.items, &.{});
        self.builder.retag(e, .struct_pattern);
        return e;
    }

    /// `N(n)`, at the head of a destructuring `let`: a newtype's base, read
    /// out under a name. Built the same way a match arm's payload pattern is,
    /// through the routine both share -- `N?(n)` reaches the same refusal
    /// there that it does here.
    fn parseNewtypePattern(self: *Parser) std.mem.Allocator.Error!ExprId {
        const at = self.cursor.current();
        _ = self.cursor.advance();
        const bare = try self.builder.addLiteral(.name_ref, at, self.rangeFrom(at));
        return self.parsePayloadPattern(at, bare);
    }

    /// The pattern a destructuring `let` takes its value apart with: a tuple,
    /// a struct, or a newtype's base.
    fn parseDestructuringPattern(self: *Parser) std.mem.Allocator.Error!ExprId {
        if (self.cursor.at(.l_paren)) return self.parseTuplePattern();
        if (self.cursor.at(.l_brace) or self.cursor.peekAt(1) == .l_brace) return self.parseStructPattern();
        return self.parseNewtypePattern();
    }

    /// `(a, b, …)`: a tuple taken apart by position, each component a
    /// pattern. The node is built whatever its arity, as a tuple literal's is.
    ///
    /// Recovery stays inside the parentheses, so every part after a mistake
    /// is read and its binders are declared. A keyword part is reported and
    /// its token taken. A token no pattern begins with is reported, and the
    /// rest of that part, up to the next `,`, goes with it. A missing comma
    /// is reported, and a part that begins after it is read as if the comma
    /// were written. Only a pattern whose `)` is never found ends short; it
    /// is marked so, and its arity is judged by nobody.
    fn parseTuplePattern(self: *Parser) std.mem.Allocator.Error!ExprId {
        const open = self.cursor.current();
        _ = self.cursor.advance();
        const close = self.delimiterEnd(open);

        var binders: std.ArrayList(ExprId) = .empty;
        defer binders.deinit(self.gpa);
        // A part that is no pattern says nothing of how many were meant, so
        // the arity of `()`, a single part or more than eight is not judged.
        var refused = false;

        // Whether the binders read on past a line a refused token took, and
        // whether one of them ended in such a token.
        var went_on = false;
        var took_a_line = false;

        while (!self.cursor.atEnd() and !self.cursor.at(.r_paren)) {
            const keyword = self.atKeywordName() and !self.atBoolLiteral();
            const component = try self.parseSubPattern();
            try binders.append(self.gpa, component);
            if (!self.cursor.at(.comma) and !self.cursor.at(.r_paren) and self.afterARefusedTokenEndingItsLine()) {
                refused = true;
                took_a_line = true;
                if (!self.listGoesOnPastARefusedLineEnd()) break;
                went_on = true;
                continue;
            }
            if (!keyword and self.builder.exprTag(component) == .err) {
                refused = true;
                // A part refused for nesting too deeply was stepped over
                // already, and leaves the cursor at what follows it.
                if (!self.cursor.at(.comma) and !self.cursor.at(.r_paren) and !self.skipToNextPart(close)) break;
            } else if (!self.cursor.at(.comma) and !self.cursor.at(.r_paren) and close != null) {
                try self.reportAt(.s_tuple, self.cursor.current(), "expected `,` or `)`", "a tuple pattern separates its binders with commas");
                if (self.atKeywordName() or self.atArmPattern() or self.cursor.at(.l_brace)) continue;
                if (!self.skipToNextPart(close)) break;
            }
            if (self.cursor.eat(.comma) == null) break;
        }

        const taken = self.closerMayHaveBeenTaken(went_on);
        const cut_short = self.cursor.eat(.r_paren) == null;
        if (cut_short) {
            if (!taken) try self.reportAt(.s_paren, open, "unclosed `(`", "this tuple pattern is never closed");
        } else if (!refused) {
            try self.checkTupleArity(open, binders.items.len, switch (binders.items.len) {
                0 => "`()` has nothing to take apart",
                1 => "bind one value with `let a = …`",
                else => too_many_help,
            });
        }

        const id = try self.builder.addCall(open, self.rangeFrom(open), .none, binders.items, &.{});
        self.builder.retag(id, .tuple_pattern);
        // Either way the parts it holds need not be the parts written.
        if (cut_short or took_a_line) self.builder.markCutShort(id);
        return id;
    }

    /// Moves to the `,` that ends the current part of a parenthesised list,
    /// or to its `)`, skipping whatever is nested between. False where the
    /// list has no `)` to bound the skip.
    fn skipToNextPart(self: *Parser, close: ?TokenId) bool {
        const end = close orelse return false;
        var i = self.cursor.current().index();
        if (i > end.index()) return false;
        var depth: usize = 0;
        while (i < end.index()) : (i += 1) {
            switch (self.cursor.tags[i]) {
                .l_paren, .l_bracket, .l_brace => depth += 1,
                .r_paren, .r_bracket, .r_brace => depth -|= 1,
                .comma => if (depth == 0) break,
                else => {},
            }
        }
        self.cursor.seek(@intCast(i));
        return true;
    }

    test "a comma after the first component makes a tuple, and a lone comma is refused" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "t.lin", .text = "fn f() -> UInt8 {\n" ++
            "    let (a, b) = (1, 2)\n" ++
            "    let g = (7)\n" ++
            "    let one = (7,)\n" ++
            "    0\n" ++
            "}" };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        const stmts = ast.blockStmts(ast.blockOf(ast.declBody(node.DeclId.at(0))));
        try testing.expectEqual(@as(usize, 3), stmts.len);

        try testing.expectEqual(node.Stmt.Tag.let_destructure, ast.stmtTag(stmts[0]));
        const pattern = ast.stmtData(stmts[0]).pattern;
        try testing.expectEqual(Expr.Tag.tuple_pattern, ast.exprTag(pattern));
        try testing.expectEqual(@as(usize, 2), ast.call(pattern).args.len);
        const literal = ast.stmtData(stmts[0]).init;
        try testing.expectEqual(Expr.Tag.tuple_literal, ast.exprTag(literal));
        try testing.expectEqual(@as(usize, 2), ast.call(literal).args.len);

        try testing.expectEqual(Expr.Tag.grouped, ast.exprTag(ast.stmtData(stmts[1]).init));

        // The refused tuple is still built, at the `(` the report names.
        const one = ast.stmtData(stmts[2]).init;
        try testing.expectEqual(Expr.Tag.tuple_literal, ast.exprTag(one));
        try testing.expectEqual(@as(u32, 1), sink.error_count);
        const refusal = sink.list.items[0];
        try testing.expectEqual(Code.s_tuple, refusal.code.?);
        try testing.expectEqual(ast.tokenSpan(ast.exprMain(one)).start, refusal.primaryLabel().?.span.start);
    }

    test "a malformed tuple pattern is one report, and the statement after it still parses" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        const cases = [_]struct { text: []const u8, codes: []const ?Code }{
            .{ .text = "let read (a, _,) = p", .codes = &.{} },
            // A component is a pattern, so tuples nest and a literal is read
            // as one; whether it matches every value is the checker's.
            .{ .text = "let ((a, b), c) = x", .codes = &.{} },
            .{ .text = "let ((a, b)) = x", .codes = &.{.s_tuple} },
            .{ .text = "let (a, 1) = x", .codes = &.{} },
            .{ .text = "let (a, =) = x", .codes = &.{.s_match} },
            .{ .text = "let (a) = x", .codes = &.{.s_tuple} },
            .{ .text = "let (a,) = x", .codes = &.{.s_tuple} },
            .{ .text = "let () = x", .codes = &.{.s_tuple} },
            .{ .text = "let (a, b, c, d, e, f, g, h, i) = x", .codes = &.{.s_tuple} },
            // A missing comma is the one mistake: the `)` after it is found.
            .{ .text = "let (c d) = x", .codes = &.{.s_tuple} },
            .{ .text = "let (a, b = x", .codes = &.{.s_paren} },
        };
        for (cases) |case| {
            const text = try std.fmt.allocPrint(gpa, "fn f() -> UInt8 {{\n    {s}\n    let after = 0\n    after\n}}\n", .{case.text});
            try testing.expectEqualSlices(?Code, case.codes, try codesOf(gpa, text));
            const r = try parseWithDiagnostics(gpa, text);
            try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "let_decl"));
        }
    }

    /// Reports that no arm pattern begins at `at`, which is the token
    /// `startsArmPattern` refused.
    fn reportNoPattern(self: *Parser, at: TokenId) !void {
        // A multi-line literal's line runs to its end, so the `=>` after it
        // would be text; the same text quoted is a pattern.
        if (self.cursor.at(.string_line)) {
            return self.reportAt(.s_match, at, "a multi-line literal is not a pattern", "write this text as a quoted literal");
        }
        // The unit type has one value, so a pattern for it would test nothing.
        if (self.cursor.at(.l_paren) and self.cursor.peekAt(1) == .r_paren) {
            return self.reportAt(.s_match, at, "`()` is not a pattern", "the unit type has one value; write `_` to match it");
        }
        // A token the lexer refused was reported where it is written.
        if (self.cursor.at(.invalid)) return;
        return self.reportAt(.s_match, at, "expected a pattern", "an arm begins with a variant, `_`, a number, a string, `true` or `false`");
    }

    /// One arm's pattern: a variant, a variant with binders, a struct, a
    /// literal, or a range.
    fn parseArmPattern(self: *Parser) std.mem.Allocator.Error!ExprId {
        const at = self.cursor.current();

        if (!self.atArmPattern()) {
            try self.reportNoPattern(at);
            return self.errExpr(at);
        }

        if (self.cursor.at(.l_paren)) return self.parseTuplePattern();

        // `true` and `false` are literals, which a pattern compares.
        if (self.atBoolLiteral()) {
            _ = self.cursor.advance();
            return self.builder.addLiteral(.bool_literal, at, self.rangeFrom(at));
        }

        if (self.cursor.at(.int_literal) or self.cursor.at(.string_literal) or self.cursor.at(.minus)) {
            return self.parsePatternBoundOrRange(at);
        }

        if (self.cursor.at(.keyword_reflect)) return self.parsePostfix(.none);

        if (self.cursor.eat(.identifier) == null) {
            return self.errExpr(at);
        }

        // A dotted name, or a range operator straight after the bare one, is
        // a range's lower bound -- a variant is never written either way.
        // Looked ahead for rather than carved into a second grammar, which is
        // what keeps `Name` and `Thing.top..=20` one production apiece.
        if (self.cursor.at(.dot) or isRangeOp(self.cursor.peek())) {
            self.cursor.index = at.index();
            return self.parsePatternBoundOrRange(at);
        }

        if (self.cursor.at(.l_brace)) {
            self.cursor.index = at.index();
            return self.parseStructPattern();
        }
        const bare = try self.builder.addLiteral(.name_ref, at, self.rangeFrom(at));
        return self.parsePayloadPattern(at, bare);
    }

    test "a tuple pattern is an arm's pattern, and a pattern stands wherever a binder does" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        const ok = "fn f(p: (UInt8, UInt8)) -> UInt8 {\n    match p {\n        (a, _) => a,\n    }\n}\n";
        try testing.expectEqualSlices(?Code, &.{}, try codesOf(gpa, ok));
        try testing.expect(std.mem.indexOf(u8, (try parseWithDiagnostics(gpa, ok)).dump, "tuple_pattern") != null);

        const cases = [_]struct { arm: []const u8, codes: []const ?Code }{
            .{ .arm = "() => 0,", .codes = &.{.s_match} },
            .{ .arm = "Some(()) => 0,", .codes = &.{.s_match} },
            .{ .arm = "Some((a, b)) => 0,", .codes = &.{} },
            .{ .arm = "Some(a, (b, c)) => 0,", .codes = &.{} },
            .{ .arm = "(a, (b, c)) => 0,", .codes = &.{} },
            .{ .arm = "S { f: (a, b) } => 0,", .codes = &.{} },
            .{ .arm = "Some(None) => 0,", .codes = &.{} },
            .{ .arm = "Ok(Point { x, y }) => 0,", .codes = &.{} },
            .{ .arm = "Reading { s, v: Some(x) } => 0,", .codes = &.{} },
            .{ .arm = "(Some(a), 0..=9) => 0,", .codes = &.{} },
            .{ .arm = "Err({ a, b }) => 0,", .codes = &.{} },
            .{ .arm = "Some(Some(-1)) => 0,", .codes = &.{} },
        };
        for (cases) |case| {
            const text = try std.fmt.allocPrint(gpa, "fn f(p: (UInt8, UInt8)) -> UInt8 {{\n    match p {{\n        {s}\n        _ => 1,\n    }}\n}}\n", .{case.arm});
            try testing.expectEqualSlices(?Code, case.codes, try codesOf(gpa, text));
        }
    }

    /// `N(n)`: what a variant or a newtype carries, taken apart under a
    /// name. Shared by a match arm and a destructuring `let`, so the two
    /// cannot read the shape two ways.
    ///
    /// `N?(n)` has no reading here. `?` marks a proven value's construction
    /// declining, and a pattern reads what a value already is -- the token
    /// that opens the fallible construction form names nothing a pattern
    /// could mean, so it is refused here rather than folded into a binder
    /// list nobody asked for.
    fn parsePayloadPattern(self: *Parser, at: TokenId, bare: ExprId) std.mem.Allocator.Error!ExprId {
        if (self.cursor.at(.question)) {
            try self.reportAt(
                .t_refine,
                self.cursor.current(),
                "a proven value has nothing to decline",
                "drop the `?`; a pattern reads what is already proven",
            );
            _ = self.cursor.advance();
        }
        return self.parseBinders(at, bare);
    }

    /// A literal, or a range built from two: `9`, `0..=9`, `0..=Thing.top`.
    ///
    /// [S-Range]'s non-associativity is the rule a range expression already
    /// enforces; a pattern's range shares it rather than restating it, so
    /// `0..9..18` is refused the same way in either position.
    fn parsePatternBoundOrRange(self: *Parser, start: TokenId) std.mem.Allocator.Error!ExprId {
        const lhs = try self.parsePatternBound();

        const op = self.cursor.peek();
        if (!isRangeOp(op)) return lhs;
        const op_token = self.cursor.current();
        _ = self.cursor.advance();

        const rhs = try self.parsePatternBound();

        const range = try self.builder.addRange(op_token, self.rangeFrom(start), lhs, rhs, op == .dot_dot_equal);

        if (isRangeOp(self.cursor.peek())) {
            try self.reportAt(
                .s_range,
                self.cursor.current(),
                "a range does not end a range",
                "neither association means anything",
            );
            _ = self.cursor.advance();
            // Reported once, above, rather than through `errExpr`, whose
            // generic "expected an expression" would say the same thing
            // twice. The dangling bound goes with its operator, so recovery
            // rests before the arrow and the arm machinery sees one mistake.
            if (self.cursor.peek() != .l_paren and startsArmPattern(self.cursor.peek())) _ = try self.parsePatternBound();
            return self.builder.addLiteral(.err, start, self.rangeFrom(start));
        }
        return range;
    }

    /// A range pattern's bound: an integer literal, a string literal, or a
    /// name -- bare, or a path to a declaration's constant, which is all
    /// the constant table ever answers. A string literal is parsed
    /// here exactly as it is anywhere else; whether it is one Unicode scalar
    /// is the checker's question, not the grammar's. Parsed the same way any
    /// name is and checked here instead of restricted in the grammar, so a
    /// bound that is none of these is `[S-Range]` naming what was written in
    /// its place.
    fn parsePatternBound(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();

        // A minus belongs to a bound the way it belongs to a literal
        // anywhere: a signed scrutinee's negative half is written directly,
        // not through a named constant. Through the same routine a
        // refinement's bound is read with, so one bound is one parser.
        if (self.cursor.at(.minus) or self.cursor.at(.int_literal)) {
            const bound = try self.parseBound();
            if (bound.digits == TokenId.none) {
                return self.builder.addLiteral(.err, start, self.rangeFrom(start));
            }
            const literal = try self.builder.addLiteral(.int_literal, bound.digits, self.rangeFrom(bound.digits));
            if (bound.minus == TokenId.none) return literal;
            return self.builder.addUnary(.negate, start, self.rangeFrom(start), literal);
        }

        if (self.cursor.at(.string_literal)) {
            _ = self.cursor.advance();
            return self.builder.addLiteral(.str_literal, start, self.rangeFrom(start));
        }

        if (self.cursor.eat(.identifier) != null) {
            var base = try self.builder.addLiteral(.name_ref, start, self.rangeFrom(start));
            while (self.cursor.at(.dot)) {
                _ = self.cursor.advance();
                const name = self.cursor.current();
                if (self.cursor.eat(.identifier) == null) {
                    try self.reportAt(.s_name, name, "expected a name after `.`", "a `.` selects a part");
                    break;
                }
                base = try self.builder.addUnary(.field, name, self.rangeFrom(start), base);
            }
            return base;
        }

        try self.reportAt(
            .s_range,
            start,
            "a range pattern's bound is a literal or a name",
            "not a literal or a name",
        );
        // Reported once, and the cursor stays put: whatever sits here is the
        // arm's own `=>` or `,` more often than not, and `errExpr`'s follow
        // set runs past both -- which deleted every arm after this one.
        return self.builder.addLiteral(.err, start, self.rangeFrom(start));
    }

    /// A binding, mutable or not. One production for both, because the two
    /// differ only in the keyword and in whether the name may be assigned
    /// again -- which is a rule about the name, not about the syntax.
    /// Where a binding ends, and what a separator written there answers.
    ///
    /// A binding ends at a `;`, at the newline after it, or at the brace
    /// closing the block it sits in. All three separate it from whatever
    /// follows; none is required where another is present.
    ///
    /// One routine, because `let x = e` and `let S { .. } = e` are one
    /// statement form with two spellings. The destructuring one had no tail at
    /// all -- it ate a `;` and returned -- so two statements written on one
    /// line raised no [S-Separator], and a next line beginning with `-` noted
    /// no continuation. The formatter reads that note to decide whether a
    /// written `;` is meaningful, so it kept one that answered nothing.
    fn endBinding(self: *Parser, init_expr: ExprId) !void {
        const separated = self.cursor.eat(.semicolon) != null;
        try self.endStatement(separated, init_expr, "this binding ends here");
    }

    /// Where a statement ends, and what a separator written there answers.
    ///
    /// [S-Separator] is a rule about statements, so every form of statement
    /// answers for it here rather than each deciding for itself. A binding
    /// enforced it and an expression statement did not, which left `a = 3 b =
    /// 4` accepted while `let a = 3 let b = 4` was refused -- one rule, two
    /// answers, and the formatter drew the boundary the parser declined to
    /// require.
    ///
    /// `produced` is what the statement parsed to. An expression already
    /// reported is why the separator is missing, so saying so as well
    /// describes one mistake twice.
    fn endStatement(self: *Parser, separated: bool, produced: ExprId, what: []const u8) !void {
        const ended = separated or
            self.cursor.precededByNewline() or
            self.cursor.at(.r_brace) or
            // `while c { .. } i` is two statements and reads as two: the block
            // that ends the first is a delimiter, so no separator is missing.
            self.cursor.precededByRBrace();
        if (!separated) try self.noteContinuation();
        if (ended or self.cursor.atEnd()) return;

        if (self.builder.exprTag(produced) != .err) {
            try self.reportAt(
                .s_separator,
                self.cursor.current(),
                "expected `;` or a newline",
                what,
            );
        }
        // A delimited run is skipped whole, so a `}` inside it closes only
        // what it opened there and not the block this statement is in. An
        // opener whose closer belongs to the block around the statement is
        // stepped over like any other token, so the skip still stops at the
        // next statement boundary rather than running past that block or to
        // the end of the file. `skippedCloserPairs` decides which closers
        // those are.
        while (!self.atStatementBoundary()) {
            const opens = self.cursor.at(.l_brace) or self.cursor.at(.l_paren) or self.cursor.at(.l_bracket);
            if (opens) if (self.delimiterEnd(self.cursor.current())) |close| if (self.skippedCloserPairs(close)) {
                self.skipBalanced();
                continue;
            };
            _ = self.cursor.advance();
        }
        _ = self.cursor.eat(.semicolon);
    }

    /// Whether `close` ends the run a skipped statement tail opened, rather
    /// than the block around the statement.
    ///
    /// Indentation is compared as text: a closer that begins its line pairs
    /// only when the statement's indentation is a prefix of the closer's, so
    /// a closer left of the statement, or one indented with other characters
    /// -- tabs against spaces -- belongs to an enclosing block.
    ///
    /// A closer after something else on its line pairs, except in a block
    /// opened on the statement's line, where the statement does not begin
    /// that line and the block's structural closer sits left of the
    /// statement. That block is missing a closer, and a closer on the `{`'s
    /// line is taken as the block's own.
    fn skippedCloserPairs(self: *Parser, close: TokenId) bool {
        const statement = self.statement;
        if (self.cursor.lineIndent(close)) |indent| return std.mem.startsWith(u8, indent, statement.indent);
        if (statement.begins_line or statement.open == .none) return true;
        if (self.delimiterEnd(statement.open)) |block_close| {
            const indent = self.cursor.lineIndent(block_close) orelse return true;
            if (std.mem.startsWith(u8, indent, statement.indent)) return true;
        }
        const end = self.lineEndAfter(self.cursor.spans[statement.open.index()].start);
        return self.cursor.spans[statement.start.index()].start > end or self.cursor.spans[close.index()].start > end;
    }

    /// Where the line holding `offset` ends: the first line break at or
    /// after it, or the end of the source.
    ///
    /// Answered from `line_end` when `offset` lies in the stretch it covers.
    /// An offset before that stretch scans only up to it, and extends it when
    /// no break lies between; any other offset scans to its own line's end.
    /// A line is therefore scanned once while queries stay on it, however
    /// many statements on it ask.
    fn lineEndAfter(self: *Parser, offset: usize) usize {
        const source = self.cursor.source;
        if (self.line_end) |known| {
            if (offset >= known.from and offset <= known.end) return known.end;
            if (offset < known.from) {
                if (std.mem.indexOfScalarPos(u8, source[0..known.from], offset, '\n')) |line_break| {
                    self.line_end = .{ .from = offset, .end = line_break };
                    return line_break;
                }
                self.line_end = .{ .from = offset, .end = known.end };
                return known.end;
            }
        }
        const end = std.mem.indexOfScalarPos(u8, source, offset, '\n') orelse source.len;
        self.line_end = .{ .from = offset, .end = end };
        return end;
    }

    test skippedCloserPairs {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        // The skip starts on the call's second line, and the `}` sits at the
        // indentation of the line the statement starts on: it closes the `{`
        // after `oops`, so the function ends where its own `}` is.
        const continued = try codesOf(gpa,
            \\fn main() -> UInt8 {
            \\    let total = add(1,
            \\            2) oops {
            \\        total
            \\    }
            \\    0
            \\}
            \\fn other() -> UInt8 { 0 }
        );
        try testing.expectEqualSlices(?Code, &.{.s_separator}, continued);

        // A `}` indented with spaces is not measured against a statement
        // indented with tabs, and one on the line of a one-line loop closes
        // that loop, whichever of the loop's statements the skip is in.
        for ([_][]const u8{
            "fn main() -> UInt8 {\n    for s in xs {\n\t\ts oops {\n    }\n    0\n}\nfn other() -> UInt8 { 0 }\n",
            "fn main() -> UInt8 {\n    for s in xs { s oops { }\n    0\n}\nfn other() -> UInt8 { 0 }\n",
            "fn main() -> UInt8 {\n    for s in xs { let a = s; a oops { }\n    0\n}\nfn other() -> UInt8 { 0 }\n",
        }) |text| {
            try testing.expectEqualSlices(?Code, &.{.s_separator}, try codesOf(gpa, text));
        }
    }

    /// `defer e`, which schedules `e` at every exit from the enclosing scope,
    /// and `defer let x = e`, the binding that schedules its own release.
    ///
    /// The expression is parsed as a statement's is and ends where one ends,
    /// so [S-Separator] answers for it through `endStatement` rather than
    /// through a rule of its own.
    fn parseDefer(self: *Parser, stmts: *std.ArrayList(StmtId)) !void {
        const at = self.cursor.current();
        _ = self.cursor.advance();

        if (self.cursor.at(.keyword_let) or self.cursor.at(.keyword_var)) {
            if (!self.cursor.precededByNewline()) return self.parseLet(stmts, at);
        }

        // Nothing to schedule. A `defer` running nothing at the scope's end is
        // what writing no `defer` already says, so the empty form is refused
        // rather than accepted as a statement with no effect.
        if (self.cursor.precededByNewline() or self.cursor.at(.r_brace) or self.cursor.at(.semicolon)) {
            try self.reportAt(
                .s_defer,
                at,
                "expected an expression after `defer`",
                "a `defer` schedules something to run",
            );
            return stmts.append(self.gpa, try self.builder.addStmt(.{
                .tag = .defer_stmt,
                .main_token = at,
                .token_range = self.rangeFrom(at),
                .data = .{ .name = .none, .annotation = .{ .name = .none }, .init = .none },
            }));
        }

        const scheduled = try self.parseFull();
        const separated = self.cursor.eat(.semicolon) != null;
        try self.endStatement(separated, scheduled, "this `defer` ends here");

        try stmts.append(self.gpa, try self.builder.addStmt(.{
            .tag = .defer_stmt,
            .main_token = at,
            .token_range = self.rangeFrom(at),
            .data = .{ .name = .none, .annotation = .{ .name = .none }, .init = scheduled },
        }));
    }

    /// `let`, `var` and a destructuring `let`, and `defer` before any of them
    /// where `deferred` is the `defer` token.
    ///
    /// `defer let x = e` appends two statements, the binding and then the
    /// `defer_release` that schedules `x.release()`. This is the one place the
    /// expansion is made: every later pass reads the pair as it reads the two
    /// statements a programmer could have written, and the formatter reads
    /// the pair back as the one form.
    fn parseLet(self: *Parser, stmts: *std.ArrayList(StmtId), deferred: TokenId) !void {
        const let_token = self.cursor.current();
        const first = if (deferred == .none) let_token else deferred;
        const keyword = self.cursor.peek().describe();
        const takes_apart = self.cursor.at(.keyword_let);
        _ = self.cursor.advance();
        // `read` marks a pattern that observes a place rather than taking a
        // value apart. It belongs to the pattern, so a plain name after it
        // is refused below and still parses as the binding it names.
        const read_token = self.cursor.eat(.keyword_read);

        // A brace starts an inferred struct pattern and a parenthesis a tuple
        // pattern. A named struct or newtype pattern puts `{`, `(` or `?`
        // after its head; an ordinary binding instead follows its name with
        // `=` or `:`.
        const destructures = self.cursor.at(.l_brace) or self.cursor.at(.l_paren) or (self.cursor.at(.identifier) and switch (self.cursor.peekAt(1)) {
            .l_brace, .l_paren, .question => true,
            else => false,
        });
        // Only where a name follows: with nothing there, the missing name is
        // the one mistake, and saying so as well describes it twice.
        if (read_token != null and !destructures and self.cursor.at(.identifier)) {
            try self.reportAt(
                .s_destructure,
                read_token.?,
                "`read` binds the parts of a pattern",
                "write a struct, newtype or tuple pattern after `let read`",
            );
        }
        // One name is bound and released: a pattern holds several values and a
        // `read` pattern owns none, so there is no one release the keyword could
        // mean. A `read` before a plain name is reported below, as it is for
        // `let`.
        if (deferred != .none and destructures) {
            try self.reportAt(
                .s_defer_let,
                read_token orelse self.cursor.current(),
                if (read_token != null) "`defer let` cannot bind by `read`" else "`defer let` binds one name",
                if (read_token != null)
                    "a `read` binding owns nothing to release; write `let read`"
                else
                    "take the value apart with `let`, then `defer` the release of each part that needs one",
            );
        }
        if (destructures) {
            // Only `let` takes a value apart. Accepting `var` here parsed to
            // the same node, so the keyword reached nothing and every binder
            // it bound was reported as declared with `let` -- a diagnostic
            // contradicting the line it points at.
            if (!takes_apart) {
                try self.reportAt(
                    .s_destructure,
                    let_token,
                    "use `let` to take a value apart",
                    "a destructuring binding is introduced by `let`",
                );
            }
            const pattern = try self.descendIntoPattern(parseDestructuringPattern);
            if (self.cursor.eat(.equal) == null) {
                try self.reportAt(.s_equals, self.cursor.current(), "expected `=`", "a destructuring `let` names what it takes apart");
            }
            // `read` before the place, where a lambda's invocation mode could
            // begin, is the pattern's marker written on the wrong side. A mode
            // is followed by its capture list. The recovered pattern reads, as
            // the marker asked.
            var reads = read_token != null;
            if (self.cursor.at(.keyword_read) and self.cursor.peekAt(1) != .l_bracket) {
                const misplaced = self.cursor.advance();
                try self.reportAt(
                    .s_destructure,
                    misplaced,
                    "`read` marks the pattern, not the place it reads",
                    "write `let read Pattern = place`",
                );
                reads = true;
            }
            const of = try self.parseInitializer();
            try self.endBinding(of);
            return stmts.append(self.gpa, try self.builder.addStmt(.{
                .tag = if (reads) .let_read_destructure else .let_destructure,
                .main_token = let_token,
                .token_range = self.rangeFrom(first),
                .data = .{ .name = .none, .annotation = .{ .name = .none }, .init = of, .pattern = pattern },
            }));
        }

        const name = self.cursor.current();
        // The message is built only when it is reported.
        if (self.cursor.at(.identifier))
            _ = self.cursor.advance()
        else
            _ = try self.expectName(.s_name, try std.fmt.allocPrint(self.sink.arena, "expected a name after {s}", .{keyword}), "a binding needs a name");

        var annotation: node.TypeRef = .{ .name = .none };
        if (self.cursor.eat(.colon) != null) annotation = try self.parseWrittenType();
        if (self.cursor.at(.equal)) {
            _ = self.cursor.advance();
        } else {
            try self.reportAt(.s_equals, self.cursor.current(), "expected `=`", "a binding needs an initialiser");
        }

        const written = try self.parseInitializer();
        // A refused `let read name` asked not to take the place, so the
        // recovered binding observes it instead of moving it, and a later use
        // of the place reports nothing further.
        const init_expr = if (read_token != null and !destructures and written != ExprId.none)
            try self.builder.addUnary(.borrow, read_token.?, self.rangeFrom(read_token.?), written)
        else
            written;

        try self.endBinding(init_expr);

        try stmts.append(self.gpa, try self.builder.addStmt(.{
            .tag = .let_decl,
            .main_token = let_token,
            .token_range = self.rangeFrom(first),
            .data = .{
                .name = name,
                .annotation = annotation,
                .init = init_expr,
            },
        }));

        // A refused `defer let read name` is `let`, so a release the keyword
        // refused is not scheduled on top of the report.
        if (deferred != .none and read_token == null and self.cursor.tags[name.index()] == .identifier) {
            const named: TokenRange = .{ .start = name, .end = TokenId.at(name.index() + 1) };
            const range: TokenRange = .{ .start = deferred, .end = named.end };
            const receiver = try self.builder.addLiteral(.name_ref, name, named);
            // The callee names no operation: it stands at `defer` and resolves
            // to nothing, and the checker finds `release` for the receiver's
            // type.
            const callee = try self.builder.addLiteral(.name_ref, deferred, .{ .start = deferred, .end = TokenId.at(deferred.index() + 1) });
            const release = try self.builder.addCall(deferred, range, callee, &.{receiver}, &.{});
            try stmts.append(self.gpa, try self.builder.addStmt(.{
                .tag = .defer_release,
                .main_token = deferred,
                .token_range = range,
                .data = .{ .name = .none, .annotation = .{ .name = .none }, .init = release },
            }));
        }
    }

    test parseLet {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "t.lin", .text = "fn f() -> UInt8 {\n" ++
            "    defer let a = open()\n" ++
            "    defer var b: UInt8 = 1\n" ++
            "    defer let P { x } = make()\n" ++
            "    defer let read Q(n) = place\n" ++
            "    defer\n" ++
            "    let c = 2\n" ++
            "    0\n" ++
            "}" };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        const stmts = ast.blockStmts(ast.blockOf(ast.declBody(node.DeclId.at(0))));
        const tags = [_]node.Stmt.Tag{
            .let_decl,        .defer_release,
            .let_decl,        .defer_release,
            .let_destructure, .let_read_destructure,
            .defer_stmt,      .let_decl,
        };
        try testing.expectEqual(tags.len, stmts.len);
        for (tags, stmts) |tag, s| try testing.expectEqual(tag, ast.stmtTag(s));

        // The binding begins at `defer` and keeps its own `let`, so the keyword
        // is read back from the tree rather than stored.
        try testing.expect(ast.stmtIsDeferredBinding(stmts[0]));
        try testing.expect(!ast.stmtIsMutable(stmts[0]));
        try testing.expect(ast.stmtIsMutable(stmts[2]));
        try testing.expect(!ast.stmtIsDeferredBinding(stmts[7]));
        try testing.expectEqualStrings("let a = open()", ast.stmtSpan(stmts[0]).slice(source.text)[6..]);

        // The release is a call on the binding's name that spells no operation,
        // and its tokens stop at the name so the initialiser is not inside it.
        const release = ast.stmtData(stmts[1]).init;
        try testing.expect(ast.callIsScheduledRelease(release));
        const receiver = ast.call(release).args[0];
        try testing.expectEqual(ast.stmtData(stmts[0]).name, ast.exprMain(receiver));
        try testing.expectEqualStrings("defer let a", ast.exprSpan(release).slice(source.text));
        try testing.expect(!ast.callIsScheduledRelease(ast.stmtData(stmts[0]).init));

        // A pattern and a `read` bind nothing a keyword could release: one
        // report each, and the `defer` before a line break is its own mistake.
        try testing.expectEqual(@as(u32, 3), sink.error_count);
        try testing.expectEqual(Code.s_defer_let, sink.list.items[0].code.?);
        try testing.expectEqual(Code.s_defer_let, sink.list.items[1].code.?);
        try testing.expectEqual(Code.s_defer, sink.list.items[2].code.?);
    }

    /// Parses a binding's initializer, and the `else` block that handles its
    /// failure where one follows.
    ///
    /// The `else` is found by `eatElse`, the rule an `if` uses, so it may begin
    /// the next line. An `if` initializer takes the first `else` itself, and a
    /// binding takes one: a second is reported once and skipped whole.
    ///
    /// A malformed binder is reported once. Everything after it up to the
    /// block is skipped, and a block missing after it is not reported again.
    fn parseInitializer(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        var m = Measure.begin(self);
        defer m.finish();

        const operand = try self.parseFull();
        m.operand();
        const at = self.eatElse() orelse return operand;

        var run: [2]ExprId = undefined;
        var n: usize = 0;
        var broken = false;
        if (self.cursor.at(.pipe_pipe)) {
            try self.reportAt(
                .s_let_else,
                self.cursor.current(),
                "expected a name between the bars",
                "write `else |error|`, or `else` alone where the failure carries nothing",
            );
            _ = self.cursor.advance();
            broken = true;
        } else if (self.cursor.eat(.pipe)) |bar| {
            const name = self.cursor.current();
            if (self.cursor.eat(.identifier) != null) {
                run[n] = try self.builder.addLiteral(.name_ref, name, self.rangeFrom(name));
                if (!self.cursor.at(.pipe)) {
                    try self.reportAt(.s_let_else, self.cursor.current(), "expected `|`", "an `else` binds one name between its bars");
                    broken = true;
                }
            } else {
                try self.reportAt(.s_name, bar, "expected a name after `|`", "`else` binds what a failure carries to one name");
                run[n] = try self.builder.addLiteral(.err, name, self.rangeFrom(name));
                broken = true;
            }
            n += 1;
            if (broken) self.skipBinder() else _ = self.cursor.advance();
        }
        const brace = self.cursor.current();
        run[n] = if (broken and !self.cursor.at(.l_brace))
            try self.builder.addLiteral(.err, brace, self.rangeFrom(brace))
        else
            try self.parseBraced("an `else` handles the failure in a block");
        n += 1;
        m.operand();
        if (!m.wrap()) return self.tooDeeplyNestedOver(at, start);

        const e = try self.builder.addCall(at, self.rangeFrom(start), operand, run[0..n], &.{});
        self.builder.retag(e, .unwrap_else);

        if (self.cursor.at(.keyword_else)) {
            try self.reportAt(
                .s_let_else,
                self.cursor.current(),
                "a binding takes one `else`",
                "the `else` before this one already handles the failure",
            );
            _ = self.cursor.advance();
            if (self.cursor.eat(.pipe_pipe) == null and self.cursor.eat(.pipe) != null) {
                self.skipBinder();
            }
            if (self.cursor.at(.l_brace)) self.skipBalanced();
        }
        return e;
    }

    test parseInitializer {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "t.lin", .text = "fn f() -> UInt8 {\n" ++
            "    let a = get() else |error| { 1 }\n" ++
            "    let b = find() else { return 2 }\n" ++
            "    let c = if ready { x } else { y } else { 3 }\n" ++
            "    let d = find()\n" ++
            "    else { 4 }\n" ++
            "    let e = if ready { x }\n" ++
            "    else { y }\n" ++
            "    let f = find() else |x y| { 5 } else { 6 }\n" ++
            "    0\n" ++
            "}" };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        const stmts = ast.blockStmts(ast.blockOf(ast.declBody(node.DeclId.at(0))));
        try testing.expectEqual(@as(usize, 6), stmts.len);

        const bound = ast.unwrapElse(ast.stmtData(stmts[0]).init);
        try testing.expectEqual(Expr.Tag.call, ast.exprTag(bound.operand));
        try testing.expectEqualStrings("error", ast.tokenText(ast.exprMain(bound.binder)));
        try testing.expectEqual(Expr.Tag.block, ast.exprTag(bound.body));

        try testing.expectEqual(ExprId.none, ast.unwrapElse(ast.stmtData(stmts[1]).init).binder);
        // An `if` initializer takes the first `else`; the second is the binding's.
        try testing.expectEqual(Expr.Tag.conditional, ast.exprTag(ast.unwrapElse(ast.stmtData(stmts[2]).init).operand));
        // An `else` may begin the next line, for a binding as for an `if`.
        try testing.expectEqual(Expr.Tag.unwrap_else, ast.exprTag(ast.stmtData(stmts[3]).init));
        try testing.expectEqual(Expr.Tag.conditional, ast.exprTag(ast.stmtData(stmts[4]).init));

        // A binder with two names and a second `else` are one report each.
        try testing.expectEqual(Expr.Tag.unwrap_else, ast.exprTag(ast.stmtData(stmts[5]).init));
        try testing.expectEqual(@as(u32, 2), sink.error_count);
        try testing.expectEqual(Code.s_let_else, sink.list.items[0].code.?);
        try testing.expectEqual(Code.s_let_else, sink.list.items[1].code.?);
    }

    /// Skips the rest of a malformed binder: through its closing bar, or up to
    /// the block or the end of the line where it has none.
    fn skipBinder(self: *Parser) void {
        while (!self.cursor.atEnd() and !self.cursor.at(.pipe) and !self.cursor.at(.l_brace) and
            !self.cursor.precededByNewline()) _ = self.cursor.advance();
        if (self.cursor.at(.pipe) and !self.cursor.precededByNewline()) _ = self.cursor.advance();
    }

    /// Consumes an `else` that continues the construct before it, on the same
    /// line or at the start of the next.
    ///
    /// A newline ends a statement, but `else` cannot begin one, so a line
    /// opening with `else` has only one reading: it continues the nearest
    /// construct still able to take it. An `if` takes it before the binding
    /// around the `if` does, because the `if` is parsed first. `if` and a
    /// binding's `else` both ask here, so the two cannot disagree about where
    /// an `else` may be written.
    fn eatElse(self: *Parser) ?TokenId {
        return self.cursor.eat(.keyword_else);
    }

    /// A complete expression, which is the only place an assignment may
    /// appear.
    ///
    /// Assignment binds looser than every operator and does not chain. It is
    /// not in the precedence table because it is not an operator on values:
    /// its left side names a binding rather than producing one, and its own
    /// value is Unit, so `a = b = c` would be assigning Unit to `b` and is a
    /// syntax error rather than a rule the checker has to state.
    ///
    /// A compound assignment is read here for the same reasons and gets the
    /// same answers. `a += b + c` updates `a` by the sum, because everything
    /// binds tighter than this does, and `a += b += c` is the syntax error
    /// `a = b = c` is.
    ///
    /// Every complete expression other than a control header's own is read
    /// here, and each sits inside delimiters or is a statement of its own, so
    /// the header's claim on the next brace ends for its duration.
    fn parseFull(self: *Parser) std.mem.Allocator.Error!ExprId {
        const saved_header = self.control_header;
        self.control_header = false;
        defer self.control_header = saved_header;

        const start = self.cursor.current();
        var m = Measure.begin(self);
        defer m.finish();

        const lhs = try self.parseExpr(1);
        m.operand();
        const tag = assignmentAt(self.cursor.peek()) orelse return lhs;

        const op = self.cursor.current();
        _ = self.cursor.advance();
        const value = try self.parseExpr(1);
        m.operand();
        if (!m.wrap()) return self.tooDeeplyNestedOver(op, start);
        return self.builder.addBinary(tag, op, self.rangeFrom(start), lhs, value);
    }

    fn parseControlHeader(self: *Parser) std.mem.Allocator.Error!ExprId {
        const saved = self.control_header;
        self.control_header = true;
        defer self.control_header = saved;
        return self.parseExpr(1);
    }

    /// Which assignment a token opens, if it opens one.
    fn assignmentAt(tag: Tag) ?node.Expr.Tag {
        return switch (tag) {
            .equal => .assign,
            .plus_equal => .add_assign,
            .minus_equal => .sub_assign,
            .star_equal => .mul_assign,
            .slash_equal => .div_assign,
            .percent_equal => .rem_assign,
            else => null,
        };
    }

    /// Precedence climbing. `min_prec` is the lowest binding power this call
    /// will consume, which is what makes left associativity fall out of
    /// recursing at one above the operator's own power.
    fn parseExpr(self: *Parser, min_prec: u8) std.mem.Allocator.Error!ExprId {
        // The chain folds left, so each operator consumed here builds a node
        // above everything read so far -- a level of tree that no further call
        // to `parseUnary` accounts for.
        var m = Measure.begin(self);
        defer m.finish();

        // `..b` and bare `..`: a range's own precedence is the loosest a call
        // to `parseExpr` ever admits, so seeing one here -- before an operand
        // was even attempted -- means the end before it was never written.
        // Compared against the table rather than spelled as a number, so a
        // renumbering cannot silently part the two.
        if (min_prec <= precedence(.dot_dot) and isRangeOp(self.cursor.peek())) {
            return self.openRangeEnd();
        }

        var lhs = try self.parseUnary();
        m.operand();

        while (true) {
            // A token the lexer refused after an operand, on its line, was
            // reported there. It is stepped over, so what follows it on the
            // line, or an operator opening the next, reads on as written.
            self.stepOverRefusedTokens();
            if (self.finishedAtALineBreak()) break;
            const op = self.cursor.peek();
            if (op == .pipe and self.atLambdaDefault()) break;
            const prec = precedence(op);
            if (prec == 0 or prec < min_prec) break;

            const op_token = self.cursor.current();
            _ = self.cursor.advance();

            if (isRangeOp(op)) {
                const start = self.builder.exprStart(lhs);

                // `a..`: nothing follows the operator that could be its high
                // end, whether the line simply ends here or the next token
                // is one that can only close something else. A bare `{` is in
                // that set: it opens the body of whatever construct holds
                // this expression, and reading it as the end swallowed the
                // body and desynchronised past the enclosing function.
                if (inExprFollow(self.cursor.peek()) or self.cursor.peek() == .l_brace or self.cursor.precededByNewline()) {
                    try self.reportOpenRangeEnd(op_token);
                    return self.builder.addLiteral(.err, start, self.rangeFrom(start));
                }

                const rhs = try self.parseExpr(prec + 1);
                m.operand();
                if (!m.wrap()) return self.tooDeeplyNestedOver(op_token, start);

                lhs = try self.builder.addRange(
                    op_token,
                    self.rangeFrom(start),
                    lhs,
                    rhs,
                    op == .dot_dot_equal,
                );

                // Non-associative: neither association a second `..`/`..=`
                // could mean is one anybody intends, so it is refused where
                // it is written rather than read either way.
                if (isRangeOp(self.cursor.peek())) {
                    try self.reportAt(
                        .s_range,
                        self.cursor.current(),
                        "a range does not end a range",
                        "neither association means anything",
                    );
                    _ = self.cursor.advance();
                    // Reported once, above, rather than through `errExpr`,
                    // whose generic "expected an expression" would say the
                    // same thing twice.
                    return self.builder.addLiteral(.err, start, self.rangeFrom(start));
                }
                continue;
            }

            const rhs = try self.parseExpr(prec + 1);
            m.operand();
            if (!m.wrap()) return self.tooDeeplyNestedOver(op_token, self.builder.exprStart(lhs));

            const start = self.builder.exprStart(lhs);
            lhs = try self.builder.addBinary(
                binaryTag(op),
                op_token,
                self.rangeFrom(start),
                lhs,
                rhs,
            );

            // Comparison is non-associative: a second one at this level would
            // be comparing against the `Bool` the first produced, which is
            // never what anyone means.
            if (isComparison(op) and isComparison(self.cursor.peek())) {
                try self.sink.addError(
                    .s_chain,
                    self.file,
                    self.cursor.spanAt(self.cursor.current()),
                    "comparisons cannot be chained",
                    "compare one pair at a time",
                );
                _ = self.cursor.advance();
                return self.errExpr(start);
            }
        }

        return lhs;
    }

    fn parseUnary(self: *Parser) std.mem.Allocator.Error!ExprId {
        // Every expression descends through here exactly once, so this is
        // where descent is counted. What is stacked rather than descended
        // through is counted by the loop that stacks it.
        if (self.atNestingLimit()) return self.tooDeeplyNested(self.cursor.current());
        self.depth += 1;
        self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;

        if (self.cursor.at(.ampersand)) {
            const mark = self.cursor.current();
            _ = self.cursor.advance();
            return self.parsePostfix(mark);
        }
        if (self.cursor.at(.star)) {
            const at = self.cursor.current();
            _ = self.cursor.advance();
            const operand = try self.parseUnary();
            return self.builder.addUnary(.dereference, at, self.rangeFrom(at), operand);
        }
        if (self.cursor.at(.keyword_borrow)) {
            const at = self.cursor.current();
            _ = self.cursor.advance();
            const operand = try self.parseUnary();
            return self.builder.addUnary(.borrow, at, self.rangeFrom(at), operand);
        }
        if (self.cursor.at(.bang) or self.cursor.at(.tilde)) {
            const tag: Expr.Tag = if (self.cursor.at(.bang)) .not else .bit_not;
            const op = self.cursor.current();
            _ = self.cursor.advance();
            const operand = try self.parseUnary();
            return self.builder.addUnary(tag, op, self.rangeFrom(op), operand);
        }
        if (self.cursor.at(.minus)) {
            const op = self.cursor.current();
            _ = self.cursor.advance();
            const operand = try self.parseUnary();
            return self.builder.addUnary(.negate, op, self.rangeFrom(op), operand);
        }
        // Only where an index is being read. What it counts back by binds as
        // tightly as what a `-` negates, so `a[^k + 1]` counts back by `k` and
        // the addition is then over a value that counts, which the checker
        // refuses -- `a[^(k + 1)]` is the one that counts back by the sum.
        if (self.cursor.at(.caret) and self.indexes > 0) {
            const op = self.cursor.current();
            _ = self.cursor.advance();
            const operand = try self.parseUnary();
            return self.builder.addUnary(.from_end, op, self.rangeFrom(op), operand);
        }
        return self.parsePostfix(.none);
    }

    /// The expression that stands where one too deep was refused. `at` is the
    /// token whose level is the one over the limit, which for a form read in a
    /// loop is behind the cursor rather than under it.
    ///
    /// The node is built here rather than through `errExpr`, which reports a
    /// missing expression and skips to the nearest follow token. Neither
    /// applies: the expression is present, and skipping again would undo the
    /// balanced step that leaves the caller's delimiter in place.
    fn tooDeeplyNested(self: *Parser, at: TokenId) std.mem.Allocator.Error!ExprId {
        return self.tooDeeplyNestedOver(at, at);
    }

    /// The expression that stands where a chain's next level was refused:
    /// `at` is the operator or suffix that would have built the level, and
    /// `from` the start of the chain the error replaces. The error covers
    /// the whole chain, so what the chain already named is still written
    /// inside it for the resolver to find.
    fn tooDeeplyNestedOver(self: *Parser, at: TokenId, from: TokenId) std.mem.Allocator.Error!ExprId {
        try self.refuseToDescend(at, "this expression nests too deeply");
        return self.builder.addLiteral(.err, at, self.rangeFrom(from));
    }

    /// Refuses to read further, and steps over what would have been read.
    ///
    /// The skip is balanced, so the delimiter the caller is waiting for is
    /// still where it expects one. Returning without consuming would leave a
    /// thousand frames each reporting the bracket it could not find, which
    /// describes one mistake a thousand times.
    fn refuseToDescend(self: *Parser, at: TokenId, what: []const u8) std.mem.Allocator.Error!void {
        try self.reportNesting(at, what);
        self.skipToEnclosingCloser();
    }

    /// [S-Nesting], reported once for the whole file: the levels past the
    /// limit are one mistake.
    fn reportNesting(self: *Parser, at: TokenId, what: []const u8) std.mem.Allocator.Error!void {
        if (self.reported_nesting) return;
        self.reported_nesting = true;
        try self.reportAt(
            .s_nesting,
            at,
            what,
            nesting_limit_label,
        );
    }

    /// Steps to the closer that ends what encloses the cursor, over every
    /// balanced group on the way. In a control header it stops at the brace
    /// that opens the construct's body, which is not part of the header: a
    /// header reads no struct literal, so a brace outside every group there
    /// is always the body's.
    fn skipToEnclosingCloser(self: *Parser) void {
        var depth: u32 = 0;
        while (!self.cursor.atEnd()) {
            if (depth == 0 and self.control_header and self.cursor.at(.l_brace)) break;
            switch (self.cursor.peek().nesting()) {
                1 => depth += 1,
                -1 => {
                    if (depth == 0) break;
                    depth -= 1;
                },
                else => {},
            }
            _ = self.cursor.advance();
        }
    }

    /// A primary expression, then whatever follows it.
    ///
    /// A `.` may follow anything that has a value, so this is a loop rather
    /// than a case in each production that happens to allow one. Methods land
    /// here too when they arrive: `p.translate(1)` is a selection followed by
    /// a call, which is the shape this already has.
    fn parsePostfix(self: *Parser, invocation_marker: TokenId) std.mem.Allocator.Error!ExprId {
        var start = self.cursor.current();
        var pending_marker = invocation_marker;

        // Every suffix wraps what precedes it, so this loop stacks levels the
        // same way an operator chain does and counts them the same way.
        var m = Measure.begin(self);
        defer m.finish();

        var named_head: ?node.TypeRef = null;
        var base = if (self.startsNamedStructLiteral()) blk: {
            const head = try self.parseWrittenType();
            const literal = try self.parseStructLiteral(start);
            try self.builder.markStructLiteralHead(literal, head);
            named_head = head;
            break :blk literal;
        } else if (pending_marker != .none and self.cursor.at(.star))
            try self.parseUnary()
        else
            try self.parsePrimary();
        m.operand();

        // Only something that denotes a value takes a suffix. A construct that
        // ends in a block does not: `while c { } (e)` is a loop and then an
        // expression, and reading the `(` as an argument list would make the
        // two one call -- which parses, and means something else entirely.
        // A region no production could read takes a selection only from the
        // line below, which continues the expression the region stands in:
        // the region was reported, and the chain is still read as written.
        const continued = self.builder.exprTag(base) == .err and self.cursor.precededByNewline() and !self.finishedAtALineBreak();
        if (!canBePostfixed(self.builder.exprTag(base)) and !continued) return self.finishArgumentMarker(base, pending_marker);

        // Whether everything read so far is names and dots. A path is what a
        // head may be, and what a head may be is what decides the one form
        // below that reads a `?` as part of a call rather than as a suffix.
        // Tracked as it is read rather than walked back over: the loop is
        // where each suffix is known, and a walk would be a second reader of
        // the shape this one builds.
        var path = named_head == null and self.builder.exprTag(base) == .name_ref;

        while (true) {
            if (self.finishedAtALineBreak()) return self.finishArgumentMarker(base, pending_marker);
            if (self.cursor.at(.dot)) {
                const dot = self.cursor.current();
                _ = self.cursor.advance();
                const name = self.cursor.current();
                const is_identifier = self.cursor.at(.identifier);
                const named = self.eatFieldName() != null;
                path = path and is_identifier;
                if (!named) {
                    try self.reportAt(.s_name, name, "expected a name after `.`", "a `.` selects a part");
                }
                if (!m.wrap()) return self.tooDeeplyNestedOver(dot, start);
                base = try self.builder.addUnary(.field, name, self.rangeFrom(start), base);

                // A selection with no name is still a selection: the `.` was
                // written and what it selects from is complete, so throwing
                // the whole thing away would leave the tree with no record
                // that anything was selected -- and the value in front of the
                // dot unresolved and untyped, which is what an editor asked at
                // that point has to read.
                //
                // The chain stops here. The token standing where the name
                // belongs was not read, and going round again would read it as
                // a call or an index, which is this deciding it means something
                // nobody wrote.
                if (!named) return self.finishArgumentMarker(base, pending_marker);
                continue;
            }
            if (self.cursor.at(.l_paren)) {
                const paren = self.cursor.current();
                base = try self.parseCall(if (pending_marker != .none) pending_marker else start, base);
                if (pending_marker != .none) {
                    self.builder.markCall(base);
                    start = pending_marker;
                    pending_marker = .none;
                }
                path = false;
                m.operand();
                if (!m.wrap()) return self.tooDeeplyNestedOver(paren, start);
                continue;
            }
            // A bracket after a value is an index. After a path, or directly
            // before a call after a name or a selection, it may instead hold a
            // function's type arguments. Which of the two it is depends on
            // what the head names, which is known only after resolution and,
            // for a method, after checking, so where the contents read both
            // ways both readings are kept.
            if (self.cursor.at(.l_bracket)) {
                const after_path = path;
                path = false;
                const open = self.cursor.current();
                const close = self.bracketMayHoldTypes(base, open, after_path);
                // One expression that begins as a length does is both the
                // index and the one length argument, so it is read once and
                // the type reading names the same node.
                const shared: ?ExprId = if (close != null and self.lengthArgumentFollows(close.?))
                    try self.tryWholeIndex(close.?)
                else
                    null;
                const types: TypeReading = if (shared) |length| blk: {
                    const first = self.builder.typeRefMark();
                    try self.builder.addTypeRef(node.lengthArgument(self.builder, TokenId.at(open.index() + 1), length));
                    break :blk .{ .types = .{ .start = first, .end = self.builder.typeRefMark() } };
                } else if (close) |end| try self.tryTypeList(end) else .none;
                const idx = shared orelse switch (types) {
                    .types => try self.tryIndex(open, close.?),
                    .none => try self.parseIndex(),
                    .too_deep => try self.skipTooDeepBracket(open, close.?),
                };
                if (!m.wrap()) return self.tooDeeplyNestedOver(open, start);
                base = try self.builder.addBinary(.index, open, self.rangeFrom(start), base, idx);
                if (types == .types) try self.builder.addBracketTypes(base, types.types);
                continue;
            }
            // In this loop rather than a production of its own, which is what
            // makes `f()?.g()` and `a?.b?` compose without a rule per order.
            //
            // `Name?(e)` is the one exception: a call head is a name or a path
            // to one, so a path immediately followed by `?(` has exactly one
            // reading -- the fallible construction form -- and not `?`
            // applied to the path and the result called, which nothing a name
            // could name would ever produce. A newline between the `?` and the
            // `(` still ends the statement, the same as any other postfix.
            //
            // A path rather than a bare name, because a type is named through
            // the module declaring it as readily as by a word in scope, and
            // which spelling was used decides nothing about what is built.
            if (self.cursor.at(.question)) {
                const mark = self.cursor.current();
                const may_construct = path and self.cursor.peekAt(1) == .l_paren;
                _ = self.cursor.advance();
                if (may_construct and self.cursor.at(.l_paren) and !self.cursor.precededByNewline()) {
                    const paren = self.cursor.current();
                    base = try self.parseCall(if (pending_marker != .none) pending_marker else start, base);
                    if (pending_marker != .none) {
                        self.builder.markCall(base);
                        start = pending_marker;
                        pending_marker = .none;
                    }
                    path = false;
                    self.builder.markFallible(base);
                    m.operand();
                    if (!m.wrap()) return self.tooDeeplyNestedOver(paren, start);
                    continue;
                }
                if (!m.wrap()) return self.tooDeeplyNestedOver(mark, start);
                base = try self.builder.addUnary(.try_, mark, self.rangeFrom(start), base);
                path = false;
                continue;
            }
            return self.finishArgumentMarker(base, pending_marker);
        }
    }

    /// The index inside a bracket and the `]` that closes it, the cursor on
    /// the `[`.
    fn parseIndex(self: *Parser) std.mem.Allocator.Error!ExprId {
        const outer_default = self.lambda_default_lists;
        self.lambda_default_lists = null;
        defer self.lambda_default_lists = outer_default;
        const open = self.cursor.advance();
        self.indexes += 1;
        defer self.indexes -= 1;
        var measure = Measure.begin(self);
        defer measure.finish();
        const idx = try self.parseTypeExpression();
        measure.operand();
        if (self.cursor.at(.comma)) {
            const tuple = try self.parseTupleBefore(open, idx, .r_bracket);
            measure.operand();
            if (!measure.wrap()) return self.tooDeeplyNestedOver(open, open);
            return tuple;
        }
        if (self.cursor.eat(.r_bracket) == null) {
            try self.reportAt(
                .s_bracket,
                self.cursor.current(),
                "expected `]`",
                "an index is written `a[i]`",
            );
        }
        return idx;
    }

    /// The `]` closing a bracket whose contents may be a function's type
    /// arguments, or null where the bracket can only index. A bracket after a
    /// name or a selection may, directly before a call's `(` on its line; a
    /// bracket after a path of names may without a call, since it can name a
    /// function as a value, `create[UInt8]`.
    fn bracketMayHoldTypes(self: *Parser, base: ExprId, open: TokenId, after_path: bool) ?TokenId {
        switch (self.builder.exprTag(base)) {
            .name_ref, .field => {},
            else => return null,
        }
        const close = self.delimiterEnd(open) orelse return null;
        if (after_path) return close;
        var after = self.cursor;
        after.seek(@intCast(close.index() + 1));
        if (after.precededByNewline() or !after.at(.l_paren)) return null;
        return close;
    }

    /// A reading of a bracket's contents that is kept only if it reads them
    /// whole, from the `[` through `close`, without a diagnostic. A reading
    /// that does not fit leaves no rows, no diagnostics and no parser state
    /// behind, and the cursor where it started.
    const Attempt = struct {
        saved: Parser,
        checkpoint: Ast.Builder.Checkpoint,
        quiet: Sink,
        /// Whether the reading ran past the nesting limit, which reading the
        /// same tokens another way would run past too.
        too_deep: bool = false,

        fn begin(self: *Attempt, parser: *Parser) void {
            self.* = .{ .saved = parser.*, .checkpoint = parser.builder.checkpoint(), .quiet = Sink.init(parser.sink.arena) };
            parser.sink = &self.quiet;
        }

        /// Whether the reading fits. A reading that does not is undone
        /// entirely. One that does keeps its rows, and keeps the parser past
        /// the `]` unless `rewind` asks for it back on the `[`.
        fn finish(self: *Attempt, parser: *Parser, close: TokenId, rewind: bool) bool {
            for (self.quiet.list.items) |said| {
                if (said.code == .s_nesting) self.too_deep = true;
            }
            var after = self.saved.cursor;
            after.seek(@intCast(close.index() + 1));
            const fits = self.quiet.list.items.len == 0 and parser.cursor.index == after.index;
            if (fits and !rewind) {
                parser.sink = self.saved.sink;
                return true;
            }
            if (fits) parser.* = self.saved else self.discard(parser);
            return fits;
        }

        fn discard(self: *Attempt, parser: *Parser) void {
            parser.* = self.saved;
            parser.builder.rollback(self.checkpoint);
            parser.type_exprs.rollback(self.checkpoint);
        }
    };

    const TypeReading = union(enum) {
        types: node.TypeRefRange,
        none,
        too_deep,
    };

    /// The bracket's contents as a nonempty list of written types, where they
    /// read as one. The cursor stays on the `[`.
    ///
    /// **Bound:** the attempt reads the bracket's contents once. A bracket
    /// that may hold types -- one before a call, or one after a path such as
    /// `items[i]` -- nested inside another is read again by each enclosing
    /// bracket's attempt, so nested brackets cost their contents times their
    /// nesting depth, and every bracket after a path is read twice. An
    /// expression written inside a type, which both readings reach, is read
    /// once and taken as it is by every later reading (`parseTypeExpression`),
    /// so the readings do not multiply through it. The depth is at most
    /// `max_nesting`, which `parseTypeArgs` and the expression parser enforce
    /// by refusing to descend further; a reading refused that way is
    /// `.too_deep`, and the bracket is not read again.
    fn tryTypeList(self: *Parser, close: TokenId) std.mem.Allocator.Error!TypeReading {
        var attempt: Attempt = undefined;
        attempt.begin(self);
        const args = try self.parseTypeArgs();
        if (!attempt.finish(self, close, true)) return if (attempt.too_deep) .too_deep else .none;
        if (args.len() == 0) return .none;
        return .{ .types = args };
    }

    /// Whether the bracket the cursor is on begins with a length argument.
    fn lengthArgumentFollows(self: *Parser, close: TokenId) bool {
        const on_bracket = self.cursor;
        defer self.cursor = on_bracket;
        _ = self.cursor.advance();
        if (!self.startsLengthArgument()) return false;
        // Several arguments cannot share one length expression. Skip groups
        // rather than speculatively parsing and discarding the entire tuple.
        while (self.cursor.index < close.index()) {
            switch (self.cursor.peek()) {
                .comma => return false,
                .l_paren, .l_bracket, .l_brace => {
                    const end = self.delimiterEnd(self.cursor.current()) orelse return false;
                    self.cursor.seek(@intCast(end.index() + 1));
                },
                else => _ = self.cursor.advance(),
            }
        }
        return true;
    }

    /// The bracket's contents as one index expression, where they read as
    /// one whole and without a diagnostic; the cursor is then past `close`.
    /// Null, with the cursor still on the `[`, where they do not.
    fn tryWholeIndex(self: *Parser, close: TokenId) std.mem.Allocator.Error!?ExprId {
        var attempt: Attempt = undefined;
        attempt.begin(self);
        const idx = try self.parseIndex();
        // A tuple key is several type arguments in the alternate reading;
        // only a single value can share one length-argument expression.
        if (self.builder.exprTag(idx) == .tuple_literal and self.builder.exprMain(idx) == attempt.saved.cursor.current()) {
            attempt.discard(self);
            return null;
        }
        return if (attempt.finish(self, close, false)) idx else null;
    }

    /// A bracket whose type reading ran past the nesting limit. Reported once,
    /// as every bracket too deep is, and stepped over whole: reading it as an
    /// index would descend just as far and report each level it gave up on.
    fn skipTooDeepBracket(self: *Parser, open: TokenId, close: TokenId) std.mem.Allocator.Error!ExprId {
        if (!self.reported_nesting) {
            self.reported_nesting = true;
            try self.reportAt(.s_nesting, open, "this expression nests too deeply", nesting_limit_label);
        }
        self.cursor.seek(@intCast(close.index() + 1));
        return self.builder.addLiteral(.err, open, .{ .start = open, .end = TokenId.at(close.index() + 1) });
    }

    /// The index reading of a bracket that also reads as types. Where the
    /// contents are no expression, the index is an error node nothing
    /// reports: whether that is a mistake depends on the head, which the
    /// checker reports once it knows.
    fn tryIndex(self: *Parser, open: TokenId, close: TokenId) std.mem.Allocator.Error!ExprId {
        var attempt: Attempt = undefined;
        attempt.begin(self);
        const idx = try self.parseIndex();
        if (attempt.finish(self, close, false)) return idx;
        self.cursor.seek(@intCast(close.index() + 1));
        return self.builder.addLiteral(.err, open, .{ .start = open, .end = TokenId.at(close.index() + 1) });
    }

    fn finishArgumentMarker(self: *Parser, base: ExprId, marker: TokenId) std.mem.Allocator.Error!ExprId {
        if (marker == .none) return base;
        return self.builder.addUnary(.marked, marker, self.rangeFrom(marker), base);
    }

    /// A braced block used as an arm.
    fn parseArm(self: *Parser) std.mem.Allocator.Error!ExprId {
        return self.parseBraced("an arm is a block");
    }

    /// `if c { … }` or `if c { … } else { … }`.
    ///
    /// The condition is brace-free: a `{` after it opens the arm, so there is
    /// no ambiguity between a condition and the block that follows it.
    fn parseConditional(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        _ = self.cursor.advance();

        const cond = try self.parseControlHeader();
        const then = try self.parseArm();

        const otherwise = if (self.eatElse() != null)
            try self.parseElseArm()
        else
            ExprId.none;

        return self.builder.addConditional(start, self.rangeFrom(start), cond, then, otherwise);
    }

    /// What follows `else`: a block, or another conditional.
    ///
    /// `else if` nests rather than chains. The tree is a conditional inside a
    /// conditional, which is exactly what it means, so no pass below needs a
    /// notion of a chain and the formatter prints the nesting back on the one
    /// line it was written on.
    ///
    /// Descent is counted here because it does not pass through `parseUnary`,
    /// where every other expression counts itself. A chain is flat in the
    /// source and deep in the tree, so an unbounded one would recurse as far
    /// as it is long.
    fn parseElseArm(self: *Parser) std.mem.Allocator.Error!ExprId {
        if (!self.cursor.at(.keyword_if)) return self.parseArm();

        if (self.atNestingLimit()) return self.tooDeeplyNested(self.cursor.current());
        self.depth += 1;
        self.deepest = @max(self.deepest, self.depth);
        defer self.depth -= 1;

        return self.parseConditional();
    }

    /// `while c { … }`. The condition is brace-free for the same reason a
    /// conditional's is: the `{` after it opens the body.
    fn parseWhile(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        _ = self.cursor.advance();

        const cond = try self.parseControlHeader();
        const body = try self.parseArm();

        return self.builder.addBinary(.while_, start, self.rangeFrom(start), cond, body);
    }

    /// `for x in xs { … }` or `for (i, x) in xs { … }`. The sequence is
    /// brace-free for the same reason a condition is: the `{` after it opens
    /// the body.
    ///
    /// The binder is a name, or a tuple pattern of names, and nothing else. An
    /// arbitrary pattern here would read as something to match each element
    /// against, which is a different feature and one the language does not
    /// have -- accepting one now would make adding it later a change in
    /// meaning rather than a change in what parses.
    ///
    /// Built call-shaped, with the sequence where a callee sits and the binder
    /// and the body in the run a call's arguments use: three children do not
    /// fit a payload holding two, and the run is where the third goes.
    fn parseFor(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        _ = self.cursor.advance();

        // `for read x` and `for inout x` observe the places rather than taking
        // them. The words are the ones a parameter uses for the same reason a
        // `match read`'s is: the binder is a lend, and `inout` is a lend the
        // body may write through.
        const walks: Expr.Tag = if (self.cursor.eat(.keyword_read) != null)
            .for_read
        else if (self.cursor.eat(.keyword_inout) != null)
            .for_inout
        else
            .for_;

        const at = self.cursor.current();
        const binder = if (self.cursor.at(.l_paren)) blk: {
            if (self.cursor.peekAt(1) != .r_paren) break :blk try self.descendIntoPattern(parseTuplePattern);
            try self.reportNoPattern(at);
            _ = self.cursor.advance();
            _ = self.cursor.advance();
            break :blk try self.builder.addLiteral(.err, at, self.rangeFrom(at));
        } else blk: {
            const name = try self.expectName(.s_name, "expected a name", "a `for` binds each element to one name");
            break :blk if (name != .none)
                try self.builder.addLiteral(.name_ref, name, self.rangeFrom(name))
            else
                try self.errExpr(at);
        };

        if (self.cursor.eat(.keyword_in) == null) {
            try self.reportAt(.s_for, self.cursor.current(), "expected `in`", "a `for` names what it walks after `in`");
        }

        const sequence = try self.parseControlHeader();
        const body = try self.parseArm();

        const e = try self.builder.addCall(start, self.rangeFrom(start), sequence, &.{ binder, body }, &.{});
        self.builder.retag(e, walks);
        return e;
    }

    test "for (i, x) binds a tuple pattern, and an empty or malformed one is one report" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        for ([_][]const u8{ "for", "for read", "for inout" }) |head| {
            const text = try std.fmt.allocPrint(gpa, "fn f() -> UInt8 {{\n    let r = {s} (i, x) in xs {{}}\n    0\n}}\n", .{head});
            const source: Source = .{ .path = "t.lin", .text = text };
            var sink = Sink.init(gpa);
            var interner: Interner = .empty;
            const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
            const ast = try parse(gpa, &source, .from(0), tokens, &sink);
            const stmts = ast.blockStmts(ast.blockOf(ast.declBody(node.DeclId.at(0))));
            const walk = ast.stmtData(stmts[0]).init;
            const binder = ast.call(walk).args[0];
            try testing.expectEqual(Expr.Tag.tuple_pattern, ast.exprTag(binder));
            try testing.expectEqual(@as(usize, 2), ast.call(binder).args.len);
            try testing.expectEqual(@as(u32, 0), sink.error_count);
        }

        const cases = [_]struct { text: []const u8, codes: []const ?Code }{
            .{ .text = "for () in xs {}", .codes = &.{.s_match} },
            .{ .text = "for (i) in xs {}", .codes = &.{.s_tuple} },
            .{ .text = "for ((a, b), c) in xs {}", .codes = &.{} },
            .{ .text = "for (i, x in xs {}", .codes = &.{.s_paren} },
        };
        for (cases) |case| {
            const text = try std.fmt.allocPrint(gpa, "fn f() -> UInt8 {{\n    let r = {s}\n    let after = 0\n    after\n}}\n", .{case.text});
            try testing.expectEqualSlices(?Code, case.codes, try codesOf(gpa, text));
        }
        const helps = try helpsOf(gpa, "fn f() -> UInt8 {\n    for () in xs {}\n    0\n}\n");
        try testing.expectEqual(@as(usize, 1), helps.len);
        try testing.expectEqualStrings("the unit type has one value; write `_` to match it", helps[0]);
    }

    /// `loop { … }`. No condition: it ends only through `break`.
    fn parseLoop(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        _ = self.cursor.advance();
        const body = try self.parseArm();
        return self.builder.addUnary(.loop_, start, self.rangeFrom(start), body);
    }

    /// `break`, `break e`, or `continue`.
    ///
    /// A bare `break` is told from one carrying a value by what follows it: a
    /// token that can end an expression means there is none, and so does a
    /// newline. `break` and `}` are adjacent often enough that guessing wrong
    /// would be routine.
    ///
    /// The newline matters as much as the brace. A statement ends at one, and
    /// that has to include this statement -- otherwise `break` on one line and
    /// a statement on the next would read as `break` carrying that statement's
    /// value, which is what the `;` used to prevent and no longer does.
    fn parseJump(self: *Parser, tag: Expr.Tag) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        _ = self.cursor.advance();

        if (tag == .continue_) {
            return self.builder.addLiteral(.continue_, start, self.rangeFrom(start));
        }

        // A `|` here opens a lambda the jump carries, except in a lambda's
        // parameter default, where it closes the list: `|x = return| x`
        // defaults to a bare `return`.
        const ends = inExprFollow(self.cursor.peek()) and (!self.cursor.at(.pipe) or self.atLambdaDefault());
        const value = if (ends or self.cursor.at(.comma) or self.cursor.precededByNewline())
            ExprId.none
        else
            try self.parseExpr(1);

        return self.builder.addUnary(tag, start, self.rangeFrom(start), value);
    }

    /// Parses a multi-line literal, which is a `\\` line and every `\\` line
    /// on the lines directly below it, as one `str_literal` whose range runs
    /// from the first line to the last.
    ///
    /// A line always runs to the end of its source line, so the next token is
    /// always on a later line; the literal takes it when it is another `\\`
    /// line. A blank line or a comment between two lines is refused rather
    /// than ending the literal, since the line below it could only be a
    /// second literal standing alone, and the literal carries on through it so
    /// that one mistake is one report. Anything else ends the literal, and the
    /// line break after its last line ends the statement as it does after any
    /// literal.
    fn parseStringLines(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        var last = self.cursor.advance();
        while (self.cursor.at(.string_line)) {
            const here = self.cursor.current();
            if (here.index() != last.index() + 1) {
                try self.reportAt(
                    .s_string,
                    TokenId.at(last.index() + 1),
                    "a comment interrupts a multi-line literal",
                    "move it above or below the literal",
                );
            } else if (self.cursor.newlinesBefore() > 1) {
                try self.reportAt(
                    .s_string,
                    here,
                    "a blank line interrupts a multi-line literal",
                    "the literal continues here; an empty line of text is written `\\\\`",
                );
            }
            last = self.cursor.advance();
        }
        return self.builder.addLiteral(.str_literal, start, .{ .start = start, .end = TokenId.at(last.index() + 1) });
    }

    /// `"a{x}b{y}c"`, whose pieces alternate text and value.
    ///
    /// The pieces are held as one run, `text, value, text, value, … text` --
    /// always odd, always beginning and ending with text, so nothing has to
    /// remember which kind sits at an index. A literal with no values at all
    /// never reaches here: the scanner gives that one token and it stays an
    /// ordinary literal.
    ///
    /// Each piece of text is a `str_literal` of its own, whose token is the
    /// `str_open`, `str_mid` or `str_close` it came from. That works because
    /// what a literal *means* is read by stripping a delimiter from each end,
    /// and all four spellings have one at each end.
    ///
    /// A construct rather than a rewrite into concatenation, for the reason
    /// [ADR 0067] gives for compound assignment: it carries evaluation order,
    /// and the formatter prints back what was written.
    fn parseInterpolation(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();

        var pieces: std.ArrayList(ExprId) = .empty;
        defer pieces.deinit(self.gpa);
        var formats: std.ArrayList(node.InterpolationFormat) = .empty;
        defer formats.deinit(self.gpa);

        while (true) {
            const piece = self.cursor.current();
            const closes = self.cursor.at(.str_close);
            _ = self.cursor.advance();
            try pieces.append(self.gpa, try self.builder.addLiteral(
                .str_literal,
                piece,
                .{ .start = piece, .end = TokenId.at(piece.index() + 1) },
            ));
            if (closes) break;

            // An empty interpolation has nothing to render and is a mistake
            // rather than an empty rendering, so it is reported where it was
            // written rather than becoming a piece that produces nothing.
            if (self.cursor.at(.str_mid) or self.cursor.at(.str_close)) {
                try self.reportAt(
                    .s_expr,
                    self.cursor.current(),
                    "an interpolation holds an expression",
                    "there is nothing between these braces",
                );
                try pieces.append(self.gpa, try self.builder.addLiteral(
                    .err,
                    self.cursor.current(),
                    .{ .start = self.cursor.current(), .end = self.cursor.current() },
                ));
                try formats.append(self.gpa, .display);
                continue;
            }

            try pieces.append(self.gpa, try self.parseFull());

            var format: node.InterpolationFormat = .display;
            if (self.cursor.at(.colon)) {
                const colon = self.cursor.advance();
                if (self.cursor.at(.format_spec)) {
                    const spec = self.cursor.advance();
                    switch (format_spec.parse(self.cursor.textOf(spec))) {
                        .format => |parsed| format = parsed,
                        .refused => |refusal| try self.reportAt(.s_format, spec, refusal.message, refusal.help),
                    }
                } else {
                    try self.reportAt(
                        .s_format,
                        colon,
                        "a colon in an interpolation begins a format spec",
                        "write the spec after `:`, as in `:>4` or `:?`, or remove the colon",
                    );
                }
            }
            try formats.append(self.gpa, format);

            // An invalid token is text the lexer has reported. Where the
            // interpolation ends in one, or one stands before its close, the
            // missing `}` is that mistake and not a second one.
            var already_diagnosed = self.cursor.previousTag() == .invalid;
            while (self.cursor.at(.invalid)) {
                _ = self.cursor.advance();
                already_diagnosed = true;
            }

            if (!self.cursor.at(.str_mid) and !self.cursor.at(.str_close)) {
                if (!already_diagnosed) try self.reportAt(
                    .s_string,
                    self.cursor.current(),
                    "expected `}`",
                    "this interpolation is never closed",
                );
                // The run still ends with text, so an error node stands in
                // for the text that would have closed it.
                try pieces.append(self.gpa, try self.builder.addLiteral(
                    .err,
                    self.cursor.current(),
                    .{ .start = self.cursor.current(), .end = self.cursor.current() },
                ));
                break;
            }
        }

        return self.builder.addInterpolation(start, self.rangeFrom(start), pieces.items, formats.items);
    }

    /// `f(a, b)`. The callee has already been parsed, because a name is a name
    /// until the `(` after it says otherwise.
    ///
    /// `f(a, b: 2)`. An argument may restate the parameter it fills: `name`
    /// is one token of lookahead -- an identifier immediately followed by
    /// `:` -- checked before `parseFull` runs, so `mutate(buffer: &scratch)`
    /// takes `buffer` as the name and parses `&scratch` as the value, and
    /// `f(a.b: 3)` never reads `a.b` as one (the `.` after `a` fails the
    /// lookahead, so the argument is positional and the `:` is left for
    /// recovery).
    ///
    /// Once an argument is named, every later argument is: a positional
    /// argument after a named one is `[S-Args]`, reported and kept, per the
    /// infallible frontend.
    fn parseCall(self: *Parser, start: TokenId, callee: ExprId) std.mem.Allocator.Error!ExprId {
        self.lists += 1;
        defer self.lists -= 1;
        _ = self.cursor.advance(); // (

        var args: std.ArrayList(ExprId) = .empty;
        defer args.deinit(self.gpa);
        var names: std.ArrayList(TokenId) = .empty;
        defer names.deinit(self.gpa);
        var naming = false;
        // Whether an argument ended in a refused token that took its line,
        // and with it the commas, arguments or `)` the line may have held.
        var took_a_line = false;

        while (!self.cursor.atEnd() and !self.cursor.at(.r_paren)) {
            const before = self.cursor.current();

            var name: TokenId = .none;
            if (self.cursor.at(.identifier) and self.cursor.peekAt(1) == .colon) {
                name = self.cursor.current();
                _ = self.cursor.advance();
                _ = self.cursor.advance(); // :
                naming = true;
            } else if (naming) {
                try self.reportAt(
                    .s_args,
                    self.cursor.current(),
                    "a positional argument follows a named one",
                    "name this argument, or move it before the names",
                );
            }

            try args.append(self.gpa, try self.parseFull());
            try names.append(self.gpa, name);

            if (self.cursor.eat(.comma) == null) {
                took_a_line = took_a_line or self.afterARefusedTokenEndingItsLine();
                if (!self.listGoesOnPastARefusedLineEnd()) break;
            }
            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        const cut = self.closerMayHaveBeenTaken(took_a_line);
        if (self.cursor.eat(.r_paren) == null and !cut) {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "this call is never closed");
        }
        const call = try self.builder.addCall(start, self.rangeFrom(start), callee, args.items, names.items);
        if (took_a_line) self.builder.markCutShort(call);
        return call;
    }

    /// `copy(p)`, the only duplication in the language.
    ///
    /// Spelled like a call and is not one: what it takes is a place rather
    /// than a value, and there is no function it could be. Written out rather
    /// than inserted, so that writing one asserts something -- a copy that can
    /// appear without being written makes every written one say nothing.
    fn parseCopy(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        _ = self.cursor.advance();

        if (self.cursor.eat(.l_paren) == null) {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `(`", "a copy names what it copies");
            return self.errExpr(start);
        }

        const of = try self.parseFull();
        if (self.cursor.eat(.r_paren) == null) {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "this copy is never closed");
        }

        const e = try self.builder.addUnary(.copy_, start, self.rangeFrom(start), of);
        return e;
    }

    /// `panic(message)` or `panic(message, at)`, dedicated termination syntax
    /// rather than a call. The second operand is the `Location` reported in
    /// place of the panic's own.
    fn parsePanic(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        _ = self.cursor.advance();

        if (self.cursor.eat(.l_paren) == null) {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `(`", "a panic names its message");
            return self.errExpr(start);
        }

        const message = try self.parseFull();
        var valid = self.builder.exprTag(message) != .err;
        var location: ExprId = .none;
        if (self.cursor.eat(.comma) != null) {
            location = try self.parseFull();
            if (self.builder.exprTag(location) == .err) valid = false;
        }
        if (self.cursor.eat(.r_paren) == null) {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "this panic is never closed");
            valid = false;
        }

        if (!valid) return self.builder.addLiteral(.err, start, self.rangeFrom(start));
        if (location != .none) return self.builder.addBinary(.panic_at, start, self.rangeFrom(start), message, location);
        return self.builder.addUnary(.panic, start, self.rangeFrom(start), message);
    }

    /// Whether a parameter's default is the word `caller` alone, which stands
    /// for the location of the call that leaves the argument out. Followed by
    /// what ends a parameter, so `caller` beginning a longer expression is the
    /// name it spells.
    fn atCallerLocation(self: *Parser) bool {
        if (!self.cursor.at(.identifier)) return false;
        if (!std.mem.eql(u8, self.cursor.textOf(self.cursor.current()), token.contextual_words.caller_location)) return false;
        return switch (self.cursor.peekAt(1)) {
            .comma, .r_paren, .pipe => true,
            else => false,
        };
    }

    /// `embed("path")` or `embed_bytes("path")`: a file the loader reads when
    /// the program is compiled. The loader reads the path before any name is
    /// resolved, so the argument is one quoted or raw string literal and
    /// nothing a name or a computation could stand for ([S-Embed]).
    ///
    /// The node is a leaf whose main token is that literal. A refused argument
    /// is skipped to its closing `)` without building nodes for it, so no
    /// expression the program cannot reach is left in the tree.
    fn parseEmbed(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        const bytes = self.cursor.peek() == .keyword_embed_bytes;
        const word = if (bytes) "embed_bytes" else "embed";
        _ = self.cursor.advance();

        if (self.cursor.eat(.l_paren) == null) {
            // The word alone is the error node, and whatever follows it is read
            // as what follows any operand, so one missing `(` is one report.
            try self.reportAt(.s_paren, self.cursor.current(), "expected `(`", "the file is named in parentheses");
            return self.builder.addLiteral(.err, start, self.rangeFrom(start));
        }

        const argument = self.cursor.current();
        if (self.cursor.peek() == .string_literal and self.cursor.peekAt(1) == .r_paren) {
            _ = self.cursor.advance();
            _ = self.cursor.advance();
            return self.builder.addLiteral(if (bytes) .embed_bytes else .embed, argument, self.rangeFrom(start));
        }

        const compiled = "the file is read when the program is compiled, so its path is written here";
        const label: []const u8 = switch (self.cursor.peek()) {
            .r_paren => "name the file here, as a string literal",
            .str_open => "an interpolated path is computed when the program runs, and the file is read before",
            .string_line => "a path is one line, written as a quoted string literal",
            .string_literal => if (self.cursor.peekAt(1) != .comma)
                compiled
            else if (self.cursor.peekAt(2) == .r_paren)
                "remove the comma after the path"
            else
                "one file is embedded at a time",
            else => compiled,
        };
        const message = try std.fmt.allocPrint(self.sink.arena, "`{s}` takes one string literal naming the file", .{word});

        // Past what was written, to the `)` that closes it.
        var depth: u32 = 0;
        var last = argument;
        while (true) {
            switch (self.cursor.peek()) {
                .eof => break,
                .l_paren, .l_bracket, .l_brace => depth += 1,
                .r_paren, .r_bracket, .r_brace => {
                    if (depth == 0) break;
                    depth -= 1;
                },
                else => {},
            }
            last = self.cursor.advance();
        }
        const written: TokenRange = .{ .start = argument, .end = if (last == argument and self.cursor.current() == argument) argument else TokenId.at(last.index() + 1) };
        const span = self.cursor.spanOf(written);
        try self.sink.addError(.s_embed, self.file, if (span.start == span.end) self.cursor.spanAt(self.cursor.current()) else span, message, label);
        if (self.cursor.eat(.r_paren) == null) {
            try self.reportAt(.s_paren, self.cursor.current(), "expected `)`", "this embed is never closed");
        }
        return self.builder.addLiteral(.err, start, self.rangeFrom(start));
    }

    /// `match e { P => body, … }`.
    ///
    /// A pattern is a name — a variant, or `_` — so it is parsed as one and
    /// read as a variant under the scrutinee's enum rather than as a value in
    /// scope. That is the distinction `Colour.Red` already draws against a
    /// bare name, and it is what lets an arm's pattern stay a `name_ref` when
    /// payloads make it carry binders.
    fn parseMatch(self: *Parser) std.mem.Allocator.Error!ExprId {
        self.lists += 1;
        defer self.lists -= 1;
        const start = self.cursor.current();
        _ = self.cursor.advance();

        // `match read k` observes rather than takes apart. The word is the
        // same one a parameter uses for the same reason: it is a lend.
        const lends = self.cursor.eat(.keyword_read) != null;

        const scrutinee = try self.parseControlHeader();

        var items: std.ArrayList(ExprId) = .empty;
        defer items.deinit(self.gpa);
        // Whether the arms read on past a line a refused token took.
        var went_on = false;

        if (self.cursor.eat(.l_brace) == null) {
            try self.reportAt(.s_brace, self.cursor.current(), "expected `{`", "a match lists its arms");
            // Still a `match`, holding the scrutinee as written, and marked
            // as missing its arms: nothing is judged of arms never written.
            const cut = try self.builder.addCall(start, self.rangeFrom(start), scrutinee, items.items, &.{});
            self.builder.retag(cut, if (lends) .match_read else .match_);
            self.builder.markCutShort(cut);
            return cut;
        }

        while (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
            const before = self.cursor.current();

            const pt = self.cursor.current();
            if (!self.atArmPattern()) {
                try self.reportNoPattern(pt);
                while (!self.cursor.atEnd() and !self.cursor.at(.r_brace) and self.cursor.eat(.comma) == null) {
                    _ = self.cursor.advance();
                }
                continue;
            }
            try items.append(self.gpa, try self.descendIntoPattern(parseArmPattern));

            if (self.cursor.eat(.fat_arrow) == null) {
                try self.reportAt(.s_match, self.cursor.current(), "expected `=>`", "an arm separates its pattern from its body");
            }

            // An arm's body is a block or an expression, as an `if` arm's
            // already is. An empty block computes nothing and has the value
            // `()`, so `=> {}` is an arm that does nothing.
            try items.append(self.gpa, if (self.cursor.at(.l_brace))
                try self.parseBraced("this arm is never closed")
            else
                try self.parseFull());

            // A comma separates arms wherever they sit, and is optional only
            // after the last. What ends the list is the brace, so an arm's own
            // shape decides nothing about what may follow it -- which is the
            // rule every other delimited list already follows.
            if (self.cursor.eat(.comma) == null and !self.cursor.at(.r_brace)) took: {
                // An arm's body that ended in a refused token ending its
                // line may have held the comma, or the brace closing the
                // `match`. The next line is an arm where it writes `=>`.
                if (self.afterARefusedTokenEndingItsLine()) {
                    if (!self.restOfLineHolds(.fat_arrow)) break;
                    went_on = true;
                    break :took;
                }
                // A `\\` line takes the rest of its line, so a comma written
                // after an arm's multi-line body is text. The block form puts
                // the comma after the block's `}`.
                const label = if (self.cursor.previousTag() == .string_line)
                    "the arm above ends in a `\\\\` line, which runs to its end; write its body as a block: `=> {`, its lines, then `},`"
                else
                    "arms are separated by commas";
                try self.reportAt(.s_match, self.cursor.current(), "expected `,`", label);
            }
            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        const cut = self.closerMayHaveBeenTaken(went_on);
        if (self.cursor.eat(.r_brace) == null and !cut) {
            try self.reportAt(.s_match, self.cursor.current(), "expected `}`", "this match is never closed");
        }

        const e = try self.builder.addCall(start, self.rangeFrom(start), scrutinee, items.items, &.{});
        self.builder.retag(e, if (lends) .match_read else .match_);
        return e;
    }

    /// The patterns a variant's payload is taken apart with, or the pattern
    /// unchanged where it takes nothing apart.
    ///
    /// Each one is a pattern rather than an expression: an arbitrary
    /// expression here would read as a value to compare against, which is a
    /// different feature and one the language does not have.
    fn parseBinders(
        self: *Parser,
        start: TokenId,
        pattern: ExprId,
    ) std.mem.Allocator.Error!ExprId {
        if (self.cursor.eat(.l_paren) == null) return pattern;

        var names: std.ArrayList(ExprId) = .empty;
        defer names.deinit(self.gpa);

        while (!self.cursor.atEnd() and !self.cursor.at(.r_paren)) {
            const before = self.cursor.current();

            try names.append(self.gpa, try self.parseSubPattern());

            if (self.cursor.eat(.comma) == null) break;
            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        if (self.cursor.eat(.r_paren) == null) {
            try self.reportAt(.s_match, self.cursor.current(), "expected `)`", "this pattern is never closed");
        }

        // A binder list holds at least one name, which is what the grammar
        // spells. Written empty it is a pattern no rule below here reads as
        // one: `_()` took the catch-all branch on its text while the tag said
        // otherwise, so three passes read it as the catch-all and the fourth
        // did not -- and the editor grammars, which do spell the rule, could
        // not parse what this accepted.
        if (names.items.len == 0) {
            try self.reportAt(
                .s_match,
                start,
                "name what the variant carries, or drop the parentheses",
                "a pattern's binder list is never empty",
            );
        }
        return self.builder.addCall(start, self.rangeFrom(start), pattern, names.items, &.{});
    }

    /// Whether a `.` or a `(` after this expression belongs to it.
    ///
    /// Listed rather than caught by an `else`, so a tag added anywhere has to
    /// be classified before the build succeeds.
    fn canBePostfixed(tag: node.Expr.Tag) bool {
        return switch (tag) {
            // A literal is postfixed like a call's result is: `make().x` and
            // `[1, 2, 3][0]` both reach into something the expression itself
            // produced, and an index is the same kind of step as a field. An
            // interpolation is a value like any other, so `"{x}".length()`
            // reaches into one the same way. `copy(x)` closes at its `)` like
            // a call, so `copy(x).length()` applies the operation to the copy.
            .str_literal, .interp, .name_ref, .reflection_root, .field, .call, .lambda, .variant_ref, .struct_literal, .grouped, .index, .array_literal, .copy_, .tuple_literal => true,
            // `embed("x")` closes at its `)` like a call, so
            // `embed("x").length()` measures the file's text.
            .embed, .embed_bytes => true,
            .block,
            .conditional,
            .while_,
            .loop_,
            .match_,
            .match_read,
            .for_,
            .for_read,
            .for_inout,
            // `!f(x)` negates the call; `!f (x)` would be the same thing, so
            // nothing may attach to the negation itself.
            .not,
            .logical_and,
            .logical_or,
            .struct_pattern,
            .tuple_pattern,
            .param_argument,
            .borrow,
            .dereference,
            .panic,
            .panic_at,
            .caller_location,
            .assign,
            .add_assign,
            .sub_assign,
            .mul_assign,
            .div_assign,
            .rem_assign,
            .break_,
            .continue_,
            .return_,
            .marked,
            // Asked once, of what `parsePrimary` returned, and a `?` node is
            // only ever built inside the suffix loop -- so this arm is about
            // where a suffix may *start*, and a `?` never starts one.
            .try_,
            // Built around a finished initializer, never by `parsePrimary`.
            .unwrap_else,
            .bit_not,
            .negate,
            // `a[^k]` counts back by `k`, and a suffix after the caret belongs
            // to `k`: the caret is read around a finished operand, so nothing
            // attaches to the counting itself.
            .from_end,
            .int_literal,
            .float_literal,
            .bool_literal,
            .unit_literal,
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
            .eq,
            .ne,
            .lt,
            .le,
            .gt,
            .ge,
            .range,
            .err,
            => false,
        };
    }

    /// `Type { x = 1, y }` or `.{ x = 1, y, ..base }`.
    ///
    /// The names and the values sit in the side array in pairs, which is what
    /// a match's arms already do -- so no payload shape is added and the
    /// reader that walks a call's arguments walks these too. The base sits in
    /// the callee slot, which a literal has no other use for.
    ///
    /// The base comes last. An item written after it is reported once and
    /// still parsed, so a misplaced base costs one error rather than the rest
    /// of the literal.
    fn parseStructLiteral(self: *Parser, start: TokenId) std.mem.Allocator.Error!ExprId {
        self.lists += 1;
        defer self.lists -= 1;
        _ = self.cursor.advance(); // {

        var items: std.ArrayList(ExprId) = .empty;
        defer items.deinit(self.gpa);
        var base = ExprId.none;
        var misplaced = false;
        // Whether the fields read on past a line a refused token took.
        var went_on = false;

        while (!self.cursor.atEnd() and !self.cursor.at(.r_brace)) {
            const before = self.cursor.current();

            if (base != ExprId.none and !misplaced) {
                misplaced = true;
                try self.reportAt(.s_base_last, before, "the base of a structure literal comes last", "write this before `..`");
            }

            const dots = self.cursor.current();
            if (self.cursor.eat(.dot_dot) != null) {
                const value = try self.parseFull();
                if (base == ExprId.none) {
                    base = value;
                } else {
                    // A second base keeps its place in the tree behind a
                    // label that names no field, so its names are still
                    // resolved and reported like any value's.
                    try items.append(self.gpa, try self.builder.addLiteral(.err, dots, .{ .start = dots, .end = TokenId.at(@intCast(dots.index() + 1)) }));
                    try items.append(self.gpa, value);
                }
                if (self.cursor.eat(.comma) == null) break;
                continue;
            }

            // `.name = value`, the removed dotted spelling, is reported once
            // and then read as the field it names.
            if (self.cursor.at(.dot) and self.cursor.peekAt(1) == .identifier) {
                try self.reportAt(.s_field, self.cursor.current(), "expected a field name", "a literal names every field it gives");
                _ = self.cursor.advance();
            }
            const fname = self.cursor.current();
            const named = self.cursor.eat(.identifier) != null;
            if (!named) {
                // The value still pairs with a label, one that names no field,
                // so the fields after it keep their own names.
                try self.reportAt(.s_field, fname, "expected a field name", "a literal names every field it gives");
                try items.append(self.gpa, try self.builder.addLiteral(.err, fname, self.rangeFrom(fname)));
                _ = self.cursor.eat(.equal);
                try items.append(self.gpa, try self.parseFull());
            } else if (self.cursor.at(.comma) or self.cursor.at(.r_brace)) {
                try items.append(self.gpa, try self.builder.addLiteral(.name_ref, fname, self.rangeFrom(fname)));
                try items.append(self.gpa, try self.builder.addLiteral(.name_ref, fname, self.rangeFrom(fname)));
            } else {
                try items.append(self.gpa, try self.builder.addLiteral(.name_ref, fname, self.rangeFrom(fname)));
                if (self.cursor.eat(.equal) == null) {
                    try self.reportAt(.s_equals, self.cursor.current(), "expected `=`", "a field is given a value");
                }
                try items.append(self.gpa, try self.parseFull());
            }

            if (self.cursor.eat(.comma) == null) {
                // Only a field can go on a structure literal: a name and
                // its `=`.
                if (!self.afterARefusedTokenEndingItsLine() or !self.cursor.at(.identifier) or self.cursor.peekAt(1) != .equal) break;
                went_on = true;
            }
            if (self.cursor.current() == before) _ = self.cursor.advance();
        }

        const cut = self.closerMayHaveBeenTaken(went_on);
        if (self.cursor.eat(.r_brace) == null and !cut) {
            try self.reportAt(.s_brace, self.cursor.current(), "expected `}`", "this literal is never closed");
        }

        const e = try self.builder.addCall(start, self.rangeFrom(start), base, items.items, &.{});
        self.builder.retag(e, .struct_literal);
        return e;
    }

    /// Scan only shorthand names and separators. An alias initializer or
    /// explicit convention before a name distinguishes captures from array elements,
    /// so nested expressions are never scanned again by this lookahead.
    fn startsCaptureLambda(self: *const Parser) bool {
        var cursor = self.cursor;
        _ = cursor.advance();
        while (!cursor.atEnd()) {
            if (cursor.at(.r_bracket)) {
                _ = cursor.advance();
                return cursor.at(.pipe) or cursor.at(.pipe_pipe);
            }
            if (cursor.at(.keyword_read) or cursor.at(.keyword_sink) or cursor.at(.keyword_inout))
                return cursor.peekAt(1) == .identifier;
            if (cursor.eat(.identifier) == null) return false;
            if (cursor.at(.equal)) return true;
            if (cursor.eat(.comma) == null) {
                if (!cursor.at(.r_bracket)) return false;
            }
        }
        return false;
    }

    /// `[a, b, c]`, whose type is the one expected of it.
    ///
    /// Built call-shaped and retagged, which is how a `match` is assembled
    /// too: same payload, same side array, and one arrangement rather than a
    /// second that could disagree about where a run of operands lives.
    fn parseArrayLiteral(self: *Parser) std.mem.Allocator.Error!ExprId {
        self.lists += 1;
        defer self.lists -= 1;
        const start = self.cursor.current();
        _ = self.cursor.advance();

        var elements: std.ArrayList(ExprId) = .empty;
        defer elements.deinit(self.gpa);

        // Whether the elements read on past a line a refused token took.
        var went_on = false;
        while (!self.cursor.at(.r_bracket) and !self.cursor.at(.eof)) {
            try elements.append(self.gpa, try self.parseFull());
            if (self.cursor.eat(.comma) == null) {
                if (!self.listGoesOnPastARefusedLineEnd()) break;
                went_on = true;
            }
        }

        const cut = self.closerMayHaveBeenTaken(went_on);
        if (self.cursor.eat(.r_bracket) == null and !cut) {
            try self.reportAt(
                .s_bracket,
                self.cursor.current(),
                "expected `]`",
                "an array literal is written `[a, b, c]`",
            );
        }

        const id = try self.builder.addCall(start, self.rangeFrom(start), .none, elements.items, &.{});
        self.builder.retag(id, .array_literal);
        return id;
    }

    fn parsePrimary(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();

        switch (self.cursor.peek()) {
            .pipe, .pipe_pipe, .keyword_read, .keyword_inout, .keyword_sink => return self.parseLambda(),
            .keyword_if => return self.parseConditional(),
            .l_bracket => return if (self.startsCaptureLambda()) self.parseLambda() else self.parseArrayLiteral(),
            .keyword_while => return self.parseWhile(),
            .keyword_for => return self.parseFor(),
            .keyword_match => return self.parseMatch(),
            .keyword_copy => return self.parseCopy(),
            .keyword_panic => return self.parsePanic(),
            .keyword_embed, .keyword_embed_bytes => return self.parseEmbed(),
            .keyword_loop => return self.parseLoop(),
            .keyword_break => return self.parseJump(.break_),
            .keyword_return => return self.parseJump(.return_),
            .keyword_continue => return self.parseJump(.continue_),

            .keyword_true, .keyword_false => {
                _ = self.cursor.advance();
                return self.builder.addLiteral(.bool_literal, start, self.rangeFrom(start));
            },

            .int_literal => {
                _ = self.cursor.advance();
                return self.builder.addLiteral(.int_literal, start, self.rangeFrom(start));
            },
            .float_literal => {
                _ = self.cursor.advance();
                return self.builder.addLiteral(.float_literal, start, self.rangeFrom(start));
            },
            .string_literal => {
                _ = self.cursor.advance();
                return self.builder.addLiteral(.str_literal, start, self.rangeFrom(start));
            },
            .str_open => return self.parseInterpolation(),
            .string_line => return self.parseStringLines(),
            .identifier => {
                _ = self.cursor.advance();
                return self.builder.addLiteral(.name_ref, start, self.rangeFrom(start));
            },
            .keyword_reflect => {
                _ = self.cursor.advance();
                return self.builder.addLiteral(.reflection_root, start, self.rangeFrom(start));
            },

            // `.Red` and `.{ … }`, where the type is the one expected here.
            // One rule rather than two: a leading `.` means the type comes
            // from context, and what follows says which part of it.
            .dot => {
                _ = self.cursor.advance();
                if (self.cursor.at(.l_brace)) return self.parseStructLiteral(start);

                const variant = self.cursor.current();
                if (self.cursor.eat(.identifier) == null) {
                    try self.reportAt(.s_name, variant, "expected a variant name or `{`", "a leading `.` selects one");
                    return self.errExpr(start);
                }
                return self.builder.addUnary(.variant_ref, variant, self.rangeFrom(start), ExprId.none);
            },

            // A block is an expression, and its value is its last one. It
            // reaches here rather than only through the constructs that take
            // one, so `{ let x = 1 ⏎ x }` may stand wherever a value may --
            // which is what the grammar says a block is.
            .l_brace => return self.parseBraced("this block is never closed"),

            .l_paren => {
                _ = self.cursor.advance();
                self.lists += 1;
                defer self.lists -= 1;
                // `()` is the unit value, spelled as its type is.
                if (self.cursor.eat(.r_paren) != null) {
                    return self.builder.addLiteral(.unit_literal, start, self.rangeFrom(start));
                }
                const inner = try self.parseFull();
                // The comma decides: `(x)` groups, and `(x, y)` is a tuple.
                if (self.cursor.at(.comma)) return self.parseTupleLiteral(start, inner);
                if (self.cursor.eat(.r_paren) == null and !self.afterARefusedTokenEndingItsLine()) {
                    try self.reportAt(.s_paren, start, "unclosed `(`", "this group is never closed");
                }
                return self.builder.addUnary(.grouped, start, self.rangeFrom(start), inner);
            },
            else => return self.errExpr(start),
        }
    }

    /// The rest of `(a, b, …)`, from the comma after its first component.
    ///
    /// A comma before the `)` is a trailing comma, so `(a,)` holds one
    /// component and is refused by the arity check rather than read as a
    /// group. The node is built whatever its arity, so the tree holds what
    /// was written.
    fn parseTupleLiteral(self: *Parser, open: TokenId, first: ExprId) std.mem.Allocator.Error!ExprId {
        return self.parseTupleBefore(open, first, .r_paren);
    }

    /// Tuple components use their enclosing delimiter, including a tuple key
    /// written directly inside an index bracket.
    fn parseTupleBefore(self: *Parser, open: TokenId, first: ExprId, closer: token.Tag) std.mem.Allocator.Error!ExprId {
        var components: std.ArrayList(ExprId) = .empty;
        defer components.deinit(self.gpa);
        try components.append(self.gpa, first);

        // Whether the components read on past a line a refused token took.
        var went_on = false;
        while (true) {
            if (self.cursor.eat(.comma) == null) {
                if (!self.listGoesOnPastARefusedLineEnd()) break;
                went_on = true;
            }
            if (self.cursor.at(closer) or self.cursor.atEnd()) break;
            try components.append(self.gpa, if (closer == .r_bracket) try self.parseTypeExpression() else try self.parseFull());
        }

        // A tuple missing a comma or its `)` may hold more than was read, and
        // so may one with a component that took its line, so the arity of
        // neither is judged.
        const taken = self.closerMayHaveBeenTaken(went_on);
        if (self.cursor.eat(closer) != null) {
            if (!went_on and !taken and closer == .r_paren) try self.checkTupleArity(open, components.items.len, one_component_help);
        } else if (taken) {
            // The line a refused token took may have held the `)`.
        } else if (!try self.skipPastMissingCommaBefore(open, closer, "a tuple separates its components with commas")) {
            try self.reportAt(if (closer == .r_bracket) .s_bracket else .s_paren, open, if (closer == .r_bracket) "unclosed `[`" else "unclosed `(`", "this tuple is never closed");
        }

        const id = try self.builder.addCall(open, self.rangeFrom(open), .none, components.items, &.{});
        self.builder.retag(id, .tuple_literal);
        return id;
    }

    test "a tuple literal is read after its first comma, and a malformed one is one report" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        const cases = [_]struct { text: []const u8, codes: []const ?Code }{
            .{ .text = "let _t = (\n        1,\n        2,\n    )", .codes = &.{} },
            .{ .text = "let _t = (1, 2, 3, 4, 5, 6, 7, 8, 9)", .codes = &.{.s_tuple} },
            .{ .text = "let _t = (1, 2 3)", .codes = &.{.s_tuple} },
            .{ .text = "let _t = (1, 2", .codes = &.{.s_paren} },
        };
        for (cases) |case| {
            const text = try std.fmt.allocPrint(gpa, "fn f() -> UInt8 {{\n    {s}\n    let after = 0\n    after\n}}\n", .{case.text});
            try testing.expectEqualSlices(?Code, case.codes, try codesOf(gpa, text));
            const r = try parseWithDiagnostics(gpa, text);
            try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "let_decl"));
        }
    }

    /// Refuses a tuple of `count` components outside two to eight, at the
    /// `(` that opens it, with `few_help` for a count below two and the one
    /// help for a count above eight saying what to write instead. One report
    /// however far outside the bound, and the caller still builds the node,
    /// so a refused tuple costs one diagnostic.
    fn checkTupleArity(self: *Parser, open: TokenId, count: usize, few_help: []const u8) !void {
        if (node.isTupleArity(count)) return;
        try self.reportAt(.s_tuple, open, "a tuple has two to eight components", if (count < node.min_tuple_arity) few_help else too_many_help);
    }

    /// A tuple's component followed by neither `,` nor `)`. Where the `(` has
    /// a matching `)`, everything up to it is one mistake: reported here and
    /// skipped, so the tuple still closes where it was written. False where
    /// there is no such `)`, which leaves the tuple unclosed.
    fn skipPastMissingComma(self: *Parser, open: TokenId, help: []const u8) !bool {
        return self.skipPastMissingCommaBefore(open, .r_paren, help);
    }

    fn skipPastMissingCommaBefore(self: *Parser, open: TokenId, closer: token.Tag, help: []const u8) !bool {
        if (self.cursor.atEnd()) return false;
        const close = self.delimiterEnd(open) orelse return false;
        try self.reportAt(.s_tuple, self.cursor.current(), if (closer == .r_bracket) "expected `,` or `]`" else "expected `,` or `)`", help);
        self.cursor.seek(@intCast(close.index() + 1));
        return true;
    }

    test "each tuple refusal says what to write instead" {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();

        const cases = [_]struct { text: []const u8, help: []const u8 }{
            .{ .text = "let _t = (7,)", .help = "`(x)` groups `x`; drop the comma, or add a second component" },
            .{ .text = "let _t = (1, 2, 3, 4, 5, 6, 7, 8, 9)", .help = "give a struct names past eight parts" },
            .{ .text = "let p: (UInt8,) = x", .help = "`(x)` groups `x`; drop the comma, or add a second component" },
            .{ .text = "let p: (A, A, A, A, A, A, A, A, A) = x", .help = "give a struct names past eight parts" },
            .{ .text = "let (a, 2 + 3) = x", .help = "a tuple pattern separates its binders with commas" },
            .{ .text = "let () = x", .help = "`()` has nothing to take apart" },
            .{ .text = "let (a) = x", .help = "bind one value with `let a = …`" },
            .{ .text = "let (a,) = x", .help = "bind one value with `let a = …`" },
            .{ .text = "let (a, b, c, d, e, f, g, h, i) = x", .help = "give a struct names past eight parts" },
            .{ .text = "let (c d) = x", .help = "a tuple pattern separates its binders with commas" },
            .{ .text = "let _t = (1, 2 3)", .help = "a tuple separates its components with commas" },
        };
        for (cases) |case| {
            const text = try std.fmt.allocPrint(gpa, "fn f() -> UInt8 {{\n    {s}\n    0\n}}\n", .{case.text});
            const helps = try helpsOf(gpa, text);
            try testing.expectEqual(@as(usize, 1), helps.len);
            try testing.expectEqualStrings(case.help, helps[0]);
        }
    }

    /// `..b`, `a..`, and bare `..`: an end has no consumer to give it meaning
    /// yet ([S-Range]). Reported once at `at` rather than through `errExpr`,
    /// whose generic "expected an expression" would say the same thing twice.
    fn reportOpenRangeEnd(self: *Parser, at: TokenId) !void {
        try self.reportAt(
            .s_range,
            at,
            "an open end awaits a consumer that gives it meaning",
            "`..b`, `a..`, and bare `..` have no consumer yet",
        );
    }

    /// `..b` and bare `..`: the lhs a range needs was never written. Consumes
    /// up to the nearest expression or statement boundary, preserving the
    /// statement after the missing endpoint.
    fn openRangeEnd(self: *Parser) std.mem.Allocator.Error!ExprId {
        const start = self.cursor.current();
        try self.reportOpenRangeEnd(start);
        _ = self.cursor.advance();
        while (!inExprFollow(self.cursor.peek()) and !self.atStatementBoundary()) {
            _ = self.cursor.advance();
        }
        return self.builder.addLiteral(.err, start, self.rangeFrom(start));
    }

    /// A region that could not be parsed.
    ///
    /// Consumes up to the nearest expression or statement boundary. A newline
    /// that ends a statement bounds the hole just as an explicit delimiter does.
    /// The parser never reaches past an unexpected token in search of an operand.
    fn errExpr(self: *Parser, start: TokenId) !ExprId {
        // An invalid token is a region the lexer has already diagnosed.
        // Reporting it again would describe one mistake twice, once as a byte
        // the lexer could not read and once as an expression that is missing
        // because of it.
        const already_diagnosed = self.cursor.peek() == .invalid;

        const e = try self.skipMalformed(start);
        const range = self.rangeFrom(start);
        if (!already_diagnosed) {
            try self.sink.addError(
                .s_expr,
                self.file,
                self.cursor.spanOf(range),
                "expected an expression",
                "this is not the start of an expression",
            );
        }
        return e;
    }

    /// Skips a region no production can read, from `start` to where an
    /// expression could end or a statement begin, and returns the error node
    /// covering it. Reports nothing: the caller has said what is wrong.
    fn skipMalformed(self: *Parser, start: TokenId) !ExprId {
        if (self.lists != 0 and self.cursor.at(.invalid)) return self.skipRefusedElement(start);
        while (!inExprFollow(self.cursor.peek()) and !self.atStatementTokenBoundary()) {
            // A preceding statement's newline does not end this malformed
            // production before it has consumed any of its own tokens. A
            // line break after a token a statement can end with ends the
            // region even before a line that continues an expression: the
            // expression around the region reads that selection itself.
            if (self.cursor.current() != start and self.regionEndsAtALineBreak()) break;
            _ = self.cursor.advance();
        }
        return self.builder.addLiteral(.err, start, self.rangeFrom(start));
    }

    /// Skips an element of a list that begins at a token the lexer refused,
    /// up to the comma or the closer that ends it at its own depth, and
    /// returns the error node covering it. The lexer reported the token, and
    /// the elements after it are read as written. It also ends where a
    /// statement would, as any malformed region does.
    ///
    /// **Bound:** the element's own tokens.
    fn skipRefusedElement(self: *Parser, start: TokenId) !ExprId {
        self.stepOverElement(start);
        return self.builder.addLiteral(.err, start, self.rangeFrom(start));
    }

    /// Steps over a list element that cannot be read, from `start` to the
    /// comma or the closer that ends it at its own depth, or to where a
    /// statement or a declaration begins.
    ///
    /// **Bound:** the element's own tokens.
    fn stepOverElement(self: *Parser, start: TokenId) void {
        var depth: usize = 0;
        while (!self.cursor.atEnd()) {
            // A line that begins a statement or a declaration ends the
            // element however many brackets it left open, so an opener with
            // no closer on the refused token's line does not take the
            // statements after it.
            if (self.cursor.current() != start and self.cursor.precededByNewline() and self.atStatementOrDeclaration()) break;
            switch (self.cursor.peek()) {
                .l_paren, .l_bracket, .l_brace => depth += 1,
                .r_paren, .r_bracket, .r_brace => {
                    if (depth == 0) break;
                    depth -= 1;
                },
                .comma => if (depth == 0) break,
                // A line break ends the element as it ends any malformed
                // region; a selection on the next line belongs to the
                // expression the element stands in.
                else => if (depth == 0 and self.cursor.current() != start and
                    (self.atStatementTokenBoundary() or self.regionEndsAtALineBreak())) break,
            }
            _ = self.cursor.advance();
        }
    }
};

// Makes every test build compile the tests `Parser` holds, including a build
// filtered to one of them, which would otherwise never look inside it.
comptime {
    _ = Parser;
}

fn parseToDump(gpa: std.mem.Allocator, text: []const u8) ![]u8 {
    return (try parseWithDiagnostics(gpa, text)).dump;
}

const Parsed = struct { dump: []u8, errors: u32 };

test "a written type's whole span runs from its first token to its last" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    // Each is written as a function's result, and its whole span is all of
    // it; `short` is the head `writtenSpan` underlines instead.
    const cases = [_]struct { written: []const u8, short: []const u8 }{
        .{ .written = "Option[UInt8]", .short = "Option" },
        .{ .written = "session.Send[Str, session.End]", .short = "session.Send" },
        .{ .written = "borrow Option[UInt8]", .short = "borrow Option" },
        .{ .written = "fn(UInt8) -> Option[UInt8]", .short = "fn(UInt8) -> Option" },
        .{ .written = "fn(UInt8) -> borrow Option[fn() -> Option[UInt8]]", .short = "fn(UInt8) -> borrow Option" },
        .{ .written = "(UInt8, Option[Bool])", .short = "(UInt8, Option[Bool])" },
        .{ .written = "[Option[UInt8]; 3]", .short = "[Option[UInt8]; 3]" },
        .{ .written = "Option[()]", .short = "Option" },
        .{ .written = "(Option[UInt8])", .short = "(Option[UInt8])" },
    };
    for (cases) |case| {
        const text = try std.fmt.allocPrint(gpa, "fn f() -> {s} {{\n}}\n", .{case.written});
        const source: Source = .{ .path = "t.lin", .text = text };
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        const returned = ast.declReturnRef(node.DeclId.at(0));
        const whole = ast.writtenWholeSpan(returned);
        try testing.expectEqualStrings(case.written, text[whole.start..whole.end]);
        const short = ast.writtenSpan(returned);
        try testing.expectEqualStrings(case.short, text[short.start..short.end]);
    }

    // Brackets never closed end the whole span at the last argument written.
    const text = "fn f() -> Option[UInt8\n";
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    const whole = ast.writtenWholeSpan(ast.declReturnRef(node.DeclId.at(0)));
    try testing.expectEqualStrings("Option[UInt8", text[whole.start..whole.end]);
}

/// Parses exactly the text given, for tests about what a program is.
fn parseProgramText(gpa: std.mem.Allocator, text: []const u8) !Parsed {
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);

    var out: std.Io.Writer.Allocating = .init(gpa);
    try dumpAst(&out.writer, &ast, @import("../syntax/program.zig").DeclarationSelection.all(ast.declCount()));
    return .{ .dump = out.written(), .errors = sink.error_count };
}

/// Parses a whole program. Text that does not begin a declaration is wrapped
/// in one, so a test about expression shape stays a test about expression
/// shape: an expression needs a function to live in, and saying so at every
/// call site would say it fifteen times.
fn parseWithDiagnostics(gpa: std.mem.Allocator, text: []const u8) !Parsed {
    const wrapped = if (std.mem.indexOf(u8, text, "fn ") != null)
        text
    else
        try std.fmt.allocPrint(gpa, "fn main() -> UInt8 {{ {s} }}", .{text});
    const source: Source = .{ .path = "t.lin", .text = wrapped };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);

    var out: std.Io.Writer.Allocating = .init(gpa);
    try dumpAst(&out.writer, &ast, @import("../syntax/program.zig").DeclarationSelection.all(ast.declCount()));
    return .{ .dump = out.written(), .errors = sink.error_count };
}

/// The rule name of every diagnostic a parse of `text` produced, in order.
/// A diagnostic carrying none is kept as `null` rather than dropped, so a test
/// asserting an exact list cannot pass because something unnamed slipped out.
fn codesOf(gpa: std.mem.Allocator, text: []const u8) ![]const ?Code {
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    _ = try parse(gpa, &source, .from(0), tokens, &sink);

    var codes: std.ArrayList(?Code) = .empty;
    for (sink.items()) |d| try codes.append(gpa, d.code);
    return codes.toOwnedSlice(gpa);
}

/// The primary label of every diagnostic a parse of `text` produced, in
/// order: what each report says to do.
fn helpsOf(gpa: std.mem.Allocator, text: []const u8) ![]const []const u8 {
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    _ = try parse(gpa, &source, .from(0), tokens, &sink);

    var helps: std.ArrayList([]const u8) = .empty;
    for (sink.items()) |d| try helps.append(gpa, if (d.primaryLabel()) |l| l.message else "");
    return helps.toOwnedSlice(gpa);
}

/// `open` repeated `n` times around `1`, closed by `close`, inside a `main`.
/// The wrappers stack, so the tree is `n + 1` tall.
fn nested(gpa: std.mem.Allocator, n: usize, open: []const u8, close: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main() -> Int64 {\n    ");
    for (0..n) |_| try text.appendSlice(gpa, open);
    try text.appendSlice(gpa, "1");
    for (0..n) |_| try text.appendSlice(gpa, close);
    try text.appendSlice(gpa, "\n}\n");
    return text.toOwnedSlice(gpa);
}

/// `n` operands joined by `op`, inside a `main`. The chain folds left, so the
/// tree is `n` tall while the parse never nests more than a frame or two.
fn joined(gpa: std.mem.Allocator, n: usize, op: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main() -> Int64 {\n    ");
    for (0..n) |i| {
        if (i != 0) try text.appendSlice(gpa, op);
        try text.appendSlice(gpa, "1");
    }
    try text.appendSlice(gpa, "\n}\n");
    return text.toOwnedSlice(gpa);
}

/// `x` under `n` `.f` suffixes, inside a `main`. Each suffix stacks a level
/// above the last, so the tree is `n + 1` tall.
fn suffixed(gpa: std.mem.Allocator, n: usize) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main() -> Int64 {\n    x");
    for (0..n) |_| try text.appendSlice(gpa, ".f");
    try text.appendSlice(gpa, "\n}\n");
    return text.toOwnedSlice(gpa);
}

/// A parameter annotated `Foo[Foo[…[u8]…]]`, whose written type is `n + 1`
/// levels of argument list deep.
fn nestedType(gpa: std.mem.Allocator, n: usize) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main(x: Foo");
    for (0..n) |_| try text.appendSlice(gpa, "[Foo");
    try text.appendSlice(gpa, "[UInt8]");
    for (0..n) |_| try text.appendSlice(gpa, "]");
    try text.appendSlice(gpa, ") -> Int64 { 1 }\n");
    return text.toOwnedSlice(gpa);
}

test "an expression at the nesting limit parses" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa, try nested(gpa, max_nesting - 1, "(", ")"));
    try testing.expectEqual(@as(usize, 0), codes.len);
}

test "an expression past the nesting limit is reported once, not crashed" {
    // Recursive descent uses a stack frame per level, and the stack is a
    // resource the language does not describe. Without the bound this aborted
    // somewhere between ten and fifteen thousand levels in a debug build, and
    // somewhere else in every other build -- a limit enforced by running out
    // rather than by a rule.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // One past the limit, so the pair with the test above pins the boundary
    // rather than bracketing it.
    for ([_]usize{ max_nesting, 50_000 }) |n| {
        const codes = try codesOf(gpa, try nested(gpa, n, "(", ")"));
        try testing.expectEqualSlices(?Code, &.{.s_nesting}, codes);
    }
}

/// A match arm whose pattern is `n` levels opened by `open` around the binder
/// `x`, each closed by `close`: `Held(Held(x))` or `S { f: S { f: x } }`.
fn nestedArmPattern(gpa: std.mem.Allocator, n: usize, open: []const u8, close: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main() -> Int64 {\n    match v {\n        ");
    for (0..n) |_| try text.appendSlice(gpa, open);
    try text.appendSlice(gpa, "x");
    for (0..n) |_| try text.appendSlice(gpa, close);
    try text.appendSlice(gpa, " => 1,\n        _ => 0,\n    }\n}\n");
    return text.toOwnedSlice(gpa);
}

/// A destructuring `let` whose tuple pattern nests `n` tuples deep.
fn nestedLetPattern(gpa: std.mem.Allocator, n: usize) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main() -> Int64 {\n    let ");
    for (0..n) |_| try text.appendSlice(gpa, "(a, ");
    try text.appendSlice(gpa, "x");
    for (0..n) |_| try text.appendSlice(gpa, ")");
    try text.appendSlice(gpa, " = v\n    1\n}\n");
    return text.toOwnedSlice(gpa);
}

test "a pattern nests to the limit an expression does, and one past it is reported once" {
    // Every pass after the parser walks a pattern a frame per level, so a
    // pattern is a level of the tree the bound measures. An arm's pattern is
    // one level below its `match`, which is one below the body, and each
    // part is one below the pattern holding it: the binder inside `n` levels
    // stands `n + 2` deep.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const forms = [_]struct { open: []const u8, close: []const u8 }{
        .{ .open = "Held(", .close = ")" },
        .{ .open = "(a, ", .close = ")" },
        .{ .open = "S { f: ", .close = " }" },
    };
    for (forms) |form| {
        try testing.expectEqual(@as(usize, 0), (try codesOf(gpa, try nestedArmPattern(gpa, max_nesting - 2, form.open, form.close))).len);
        for ([_]usize{ max_nesting - 1, 50_000 }) |n| {
            try testing.expectEqualSlices(?Code, &.{.s_nesting}, try codesOf(gpa, try nestedArmPattern(gpa, n, form.open, form.close)));
        }
    }

    // A `let`'s pattern is one level below the body, as an expression
    // statement is.
    try testing.expectEqual(@as(usize, 0), (try codesOf(gpa, try nestedLetPattern(gpa, max_nesting - 1))).len);
    for ([_]usize{ max_nesting, 50_000 }) |n| {
        try testing.expectEqualSlices(?Code, &.{.s_nesting}, try codesOf(gpa, try nestedLetPattern(gpa, n)));
    }
}

test "a tuple nests to the limit a group does, and one past it is reported once" {
    // A tuple is one level, as a group is: its components are read one level
    // below the `(`, and the commas between them stack nothing.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    try testing.expectEqual(@as(usize, 0), (try codesOf(gpa, try nested(gpa, max_nesting - 1, "(1, ", ")"))).len);
    for ([_]usize{ max_nesting, 50_000 }) |n| {
        const codes = try codesOf(gpa, try nested(gpa, n, "(1, ", ")"));
        try testing.expectEqualSlices(?Code, &.{.s_nesting}, codes);
    }

    // A tuple type and a grouped type are each one level of written type, as
    // an argument list is: a parameter's type holds as many of any of them.
    // Past the limit the refused type still ends at its own `)`, so the types
    // enclosing it close where they were written.
    for ([_][]const u8{ "(UInt8, ", "(" }) |open| {
        try testing.expectEqual(@as(usize, 0), (try codesOf(gpa, try nestedParenType(gpa, max_nesting, open))).len);
        try testing.expectEqualSlices(?Code, &.{.s_nesting}, try codesOf(gpa, try nestedParenType(gpa, max_nesting + 1, open)));
    }
}

/// A parameter annotated with `n` parenthesised types around `UInt8`, each
/// opened by `open`: `(UInt8, (UInt8, …))` or `((…))`.
fn nestedParenType(gpa: std.mem.Allocator, n: usize, open: []const u8) ![]const u8 {
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main(_x: ");
    for (0..n) |_| try text.appendSlice(gpa, open);
    try text.appendSlice(gpa, "UInt8");
    for (0..n) |_| try text.appendSlice(gpa, ")");
    try text.appendSlice(gpa, ") -> Int64 { 1 }\n");
    return text.toOwnedSlice(gpa);
}

test "brackets before calls past the nesting limit are reported once" {
    // Each bracket is read as types before it is read as an index; a type
    // reading that runs past the limit is the one report, rather than one
    // report per level the index reading would then give up on.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var inner: std.ArrayList(u8) = .empty;
    try inner.appendSlice(gpa, "0");
    for (0..400) |_| {
        const wrapped = try std.fmt.allocPrint(gpa, "g[[UInt8; {s}]](0)", .{inner.items});
        inner.clearRetainingCapacity();
        try inner.appendSlice(gpa, wrapped);
    }
    const text = try std.fmt.allocPrint(gpa, "fn main() -> UInt8 {{\n    {s}\n}}\n", .{inner.items});
    const codes = try codesOf(gpa, text);
    try testing.expectEqualSlices(?Code, &.{.s_nesting}, codes);
}

test "a bracket read as types and as an index keeps one copy of an array length inside it" {
    // `a[B[[UInt8; E]]]` reads its bracket as type arguments and as an index,
    // and the index reads `B[...]` both ways again. Each reading that holds
    // the array type holds the same length expression, read once, so the
    // tree grows with the nesting and not with the readings multiplied.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var counts: [2]usize = undefined;
    for ([_]usize{ 6, 12 }, &counts) |levels, *count| {
        var inner: std.ArrayList(u8) = .empty;
        try inner.appendSlice(gpa, "0");
        for (0..levels) |_| {
            const wrapped = try std.fmt.allocPrint(gpa, "a[B[[UInt8; {s}]]]", .{inner.items});
            inner.clearRetainingCapacity();
            try inner.appendSlice(gpa, wrapped);
        }
        const text = try std.fmt.allocPrint(gpa, "fn main() -> UInt8 {{\n    {s}\n}}\n", .{inner.items});
        const source: Source = .{ .path = "t.lin", .text = text };
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expectEqual(@as(u32, 0), sink.error_count);
        count.* = ast.exprCount();
    }
    // Twice the nesting is at most a few times the expressions.
    try testing.expect(counts[1] <= counts[0] * 4);
}

test "tuple index components do not multiply alternate readings" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var counts: [2]usize = undefined;
    for ([_]usize{ 4, 8 }, &counts) |levels, *count| {
        var inner: std.ArrayList(u8) = .empty;
        try inner.appendSlice(gpa, "index");
        for (0..levels) |_| {
            const wrapped = try std.fmt.allocPrint(gpa, "grid[{s}, 0]", .{inner.items});
            inner.clearRetainingCapacity();
            try inner.appendSlice(gpa, wrapped);
        }
        const text = try std.fmt.allocPrint(gpa, "fn main() -> UInt8 {{ {s} }}\n", .{inner.items});
        const source: Source = .{ .path = "t.lin", .text = text };
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expectEqual(@as(u32, 0), sink.error_count);
        count.* = ast.exprCount();
    }
    try testing.expect(counts[1] <= counts[0] * 3);
}

test "an expression inside a type is read once however long it is" {
    // A length of six hundred terms holds more tokens than the nesting limit
    // has levels, and a callable type's default is read through the same
    // reuse. Twice the brackets around either is about twice the
    // expressions: the length is read once, and each default once.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var long: std.ArrayList(u8) = .empty;
    try long.appendSlice(gpa, "1");
    for (0..599) |_| try long.appendSlice(gpa, " + 1");

    const wraps = .{ "a[B[[UInt8; {s}]]]", "a[B[fn(x: UInt8 = {s}) -> UInt8]]", "a[B[fn(x: UInt8 = {s}) -> UInt8]]" };
    const innermost = [_][]const u8{ long.items, "0", "values[^1]" };
    inline for (wraps, innermost) |wrap, first| {
        var counts: [2]usize = undefined;
        for ([_]usize{ 8, 16 }, &counts) |levels, *count| {
            var inner: std.ArrayList(u8) = .empty;
            try inner.appendSlice(gpa, first);
            for (0..levels) |_| {
                const wrapped = try std.fmt.allocPrint(gpa, wrap, .{inner.items});
                inner.clearRetainingCapacity();
                try inner.appendSlice(gpa, wrapped);
            }
            const text = try std.fmt.allocPrint(gpa, "fn main() -> UInt8 {{\n    {s}\n}}\n", .{inner.items});
            const source: Source = .{ .path = "t.lin", .text = text };
            var sink = Sink.init(gpa);
            var interner: Interner = .empty;
            const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
            const ast = try parse(gpa, &source, .from(0), tokens, &sink);
            try testing.expectEqual(@as(u32, 0), sink.error_count);
            count.* = ast.exprCount();
        }
        try testing.expect(counts[1] <= counts[0] * 3);
    }
}

test "a chain of operators is bounded the same way" {
    // The count is kept where every expression passes through, so a form that
    // nests without a delimiter is bounded by the same rule rather than by a
    // second one that has to be remembered.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa, try nested(gpa, 50_000, "-", ""));
    try testing.expectEqualSlices(?Code, &.{.s_nesting}, codes);
}

test "a chain of binary operators is bounded by the tree it builds" {
    // A binary chain is read in a loop, one frame per operand, while the tree
    // it folds grows a level per operator. Counting frames bounds nothing
    // here: the tree reached the depth the later passes die at while the
    // parser was still two levels down.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // Not a comparison: those are non-associative, so a chain of them is a
    // different diagnostic long before it is a deep one.
    for ([_][]const u8{ " + ", " * ", " && " }) |op| {
        const at = try codesOf(gpa, try joined(gpa, max_nesting, op));
        try testing.expectEqual(@as(usize, 0), at.len);

        const past = try codesOf(gpa, try joined(gpa, max_nesting + 1, op));
        try testing.expectEqualSlices(?Code, &.{.s_nesting}, past);
    }
}

test "a chain of selections is bounded by the tree it builds" {
    // The suffix loop stacks a `field` node per `.`, the same way the operator
    // loop stacks a binary one.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const at = try codesOf(gpa, try suffixed(gpa, max_nesting - 1));
    try testing.expectEqual(@as(usize, 0), at.len);

    const past = try codesOf(gpa, try suffixed(gpa, max_nesting));
    try testing.expectEqualSlices(?Code, &.{.s_nesting}, past);
}

test "an operand already read counts against the levels stacked above it" {
    // The height of a chain is the tallest operand plus the operators above
    // it, not the greater of the two. A count that only took the maximum
    // would accept a tree of a quarter million levels built from a thousand
    // chains of a thousand.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // `(1 + … + 1) + 1 + … + 1`: the parenthesised operand is `half + 1` tall
    // and every term after it stacks one more.
    const half = max_nesting / 2;
    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main() -> Int64 {\n    (");
    for (0..half) |i| {
        if (i != 0) try text.appendSlice(gpa, " + ");
        try text.appendSlice(gpa, "1");
    }
    try text.appendSlice(gpa, ")");
    const spare = max_nesting - (half + 1);
    for (0..spare) |_| try text.appendSlice(gpa, " + 1");

    const at = try codesOf(gpa, try std.fmt.allocPrint(gpa, "{s}\n}}\n", .{text.items}));
    try testing.expectEqual(@as(usize, 0), at.len);

    try text.appendSlice(gpa, " + 1");
    const past = try codesOf(gpa, try std.fmt.allocPrint(gpa, "{s}\n}}\n", .{text.items}));
    try testing.expectEqualSlices(?Code, &.{.s_nesting}, past);
}

test "a written type past the nesting limit is reported, not crashed" {
    // A written type is read by the same recursion an expression is and walked
    // by the same later passes, so it answers to the same number. Unbounded,
    // this ran the parser out of stack inside `parseTypeArgs`.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const at = try codesOf(gpa, try nestedType(gpa, max_nesting - 1));
    try testing.expectEqual(@as(usize, 0), at.len);

    for ([_]usize{ max_nesting, 50_000 }) |n| {
        const codes = try codesOf(gpa, try nestedType(gpa, n));
        try testing.expectEqualSlices(?Code, &.{.s_nesting}, codes);
    }
}

test "a callable type past the nesting limit remains dumpable" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var text: std.ArrayList(u8) = .empty;
    try text.appendSlice(gpa, "fn main(_outer: ");
    for (0..max_nesting + 1) |_| try text.appendSlice(gpa, "fn(read _x: ");
    try text.appendSlice(gpa, "UInt8");
    for (0..max_nesting + 1) |_| try text.appendSlice(gpa, ") -> UInt8");
    try text.appendSlice(gpa, ") -> UInt8 {\n    0\n}\n");

    const parsed = try parseWithDiagnostics(gpa, text.items);
    try testing.expect(parsed.errors >= 1);
}

test "a chain folded around a written type is not charged to the type" {
    // A type is counted from where it is written. What it is not counted
    // against is a level that nests nothing above it: a chain folds sideways
    // and no pass reading the type is inside it. Carrying the type's depth
    // back as though it were the operand's height made the two sum, and the
    // diagnostic then named the chain.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // A parenthesised block, so the chain has an operand a `let` can sit in;
    // the expression tree of that operand is a handful of levels whatever the
    // annotation says.
    const inChain = struct {
        fn f(a: std.mem.Allocator, deep_type: usize, terms: usize) ![]const u8 {
            var text: std.ArrayList(u8) = .empty;
            try text.appendSlice(a, "fn main() -> Int64 {\n    ({\n        let _x: Foo");
            for (0..deep_type) |_| try text.appendSlice(a, "[Foo");
            try text.appendSlice(a, "[UInt8]");
            for (0..deep_type) |_| try text.appendSlice(a, "]");
            try text.appendSlice(a, " = 1\n        1\n    })");
            for (0..terms) |_| try text.appendSlice(a, " + 1");
            try text.appendSlice(a, "\n}\n");
            return text.toOwnedSlice(a);
        }
    }.f;

    // Neither construct is within three hundred levels of the limit, and the
    // sum of the two is over it. Adding them refused this and named the chain.
    const codes = try codesOf(gpa, try inChain(gpa, 700, 400));
    try testing.expectEqual(@as(usize, 0), codes.len);

    // What the type is still charged for is what it is written inside: the
    // frames open above it are levels a later pass really does spend. Written
    // a few levels in, a type at the limit is over it -- and the diagnostic
    // names the type, whatever the chain around it is doing.
    const past = try codesOf(gpa, try inChain(gpa, max_nesting - 1, 400));
    try testing.expectEqualSlices(?Code, &.{.s_nesting}, past);
}

test "a missing operand becomes an err in that slot, not a lost statement" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let x = 1 + ;
        \\    let y = 2;
        \\    2
        \\}
    );
    // The addition survives with an err right operand.
    try testing.expect(std.mem.indexOf(u8, r.dump, "add") != null);
    try testing.expect(std.mem.indexOf(u8, r.dump, "err") != null);
    // The following statement still parses.
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "let_decl"));
    try testing.expectEqual(@as(u32, 1), r.errors);
}

test "expression recovery preserves statements after a line break" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const source =
        \\fn main() -> UInt8 {
        \\    let first: UInt8 = 1 + / 2
        \\    let second: UInt8 = 3 + / 4
        \\    first + second
        \\}
    ;
    const parsed = try parseWithDiagnostics(gpa, source);
    try testing.expectEqual(@as(u32, 2), parsed.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, parsed.dump, "let_decl"));
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, parsed.dump, "name_ref"));
}

test "expression recovery preserves a following expression tail" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const parsed = try parseWithDiagnostics(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let first: UInt8 = 1 + / 2
        \\    first
        \\}
    );
    try testing.expectEqual(@as(u32, 1), parsed.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, parsed.dump, "name_ref"));
}

test "expression recovery retains a malformed line after a complete statement" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    for ([_][]const u8{ "1\n/ 2", "1\n/ 2\n3", "1\n/ 2; 3", "1\n/ 2\nlet next = 3\nnext" }) |source| {
        const parsed = try parseWithDiagnostics(arena.allocator(), source);
        try testing.expectEqual(@as(u32, 1), parsed.errors);
        try testing.expectEqual(@as(usize, 1), std.mem.count(u8, parsed.dump, " err tokens "));
        try testing.expect(std.mem.indexOf(u8, parsed.dump, "\"2\"") == null);
        if (std.mem.indexOf(u8, source, "3") != null) {
            try testing.expect(std.mem.indexOf(u8, parsed.dump, "\"3\"") != null);
        }
    }
}

test "recovery never invents an operand" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // `a + / b` must not become add(a, b): the parser may not reach past `/`
    // looking for something that would fit.
    const r = try parseWithDiagnostics(arena.allocator(), "a + / b");
    try testing.expect(std.mem.indexOf(u8, r.dump, "err") != null);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "name_ref"));
}

test "an unclosed paren is bounded by end of input" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "(1 + ");
    try testing.expect(std.mem.indexOf(u8, r.dump, "grouped") != null);
    try testing.expect(r.errors >= 1);
}

test "one malformed region produces one diagnostic" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { let x = ; }");
    try testing.expectEqual(@as(u32, 1), r.errors);
}

test "a missing name is reported without losing the binding" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "let = 1;\nlet y = 2;\ny");
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "let_decl"));
    try testing.expect(r.errors >= 1);
}

test "a borrowed let pattern parses to the read destructuring statement" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "let read Label(raw) = label\nlet read { x, y: _ } = point\nlet Label(owned) = label\n0");
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "let_read_destructure"));
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, r.dump, "destructure"));
}

test "a borrowed let marker needs a pattern and a let" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // A name after `read` is refused and still binds, so what follows it
    // resolves; `var read` is refused as any destructuring `var` is.
    const named = try codesOf(arena.allocator(), "fn main() -> UInt8 {\n    let read other = 3\n    other\n}\n");
    try testing.expectEqualSlices(?Code, &.{.s_destructure}, named);
    const mutable = try codesOf(arena.allocator(), "fn main() -> UInt8 {\n    var read Point { x } = point\n    x\n}\n");
    try testing.expectEqualSlices(?Code, &.{.s_destructure}, mutable);

    const unnamed = try codesOf(arena.allocator(), "fn main() -> UInt8 {\n    let read = 3\n    0\n}\n");
    try testing.expectEqualSlices(?Code, &.{.s_name}, unnamed);

    const r = try parseWithDiagnostics(arena.allocator(), "let read other = 3\nother");
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "let_decl"));
}

test "a missing semicolon does not swallow the next statement" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "let x = 1\nlet y = 2;\ny");
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "let_decl"));
}

test "a binding whose initialiser was reported does not also want a semicolon" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // The unterminated string is the mistake; the missing semicolon is its
    // consequence, and reporting both describes one error twice.
    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let s = "unterminated
        \\}
    );
    try testing.expectEqual(@as(u32, 1), r.errors);
}

test "a region the lexer already diagnosed is not diagnosed again" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // The lexer reports the invalid bytes; the parser must not also report a
    // missing expression caused by them.
    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { let x = ###; }");
    try testing.expectEqual(@as(u32, 1), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.dump, "err") != null);
}

test "parsing terminates on adversarial input" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    for ([_][]const u8{ "((((", "+++", "let let let", ")))", "let = = =", "1 + + + 2", ";;;;", "let" }) |text| {
        const r = try parseWithDiagnostics(arena.allocator(), text);
        try testing.expect(r.dump.len > 0);
    }
}

test "an entry point with an annotated binding and a conversion" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // A conversion has no node of its own: it is a call, and which calls those
    // are is settled by what the callee name reaches.
    const got = try parseToDump(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let x: Int64 = 4;
        \\    UInt8(x) + 1
        \\}
    );
    try testing.expect(std.mem.indexOf(u8, got, "let_decl") != null);
    try testing.expect(std.mem.indexOf(u8, got, "call") != null);
}

test "a file that is not declarations is reported" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const r = try parseProgramText(arena.allocator(), "1 + 2");
    try testing.expectEqual(@as(u32, 1), r.errors);
    // Still a tree: the parser has no error path.
    try testing.expect(r.dump.len > 0);
}

test "a second declaration is a second declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    // Once a program is a list, more than one declaration is the point rather
    // than a mistake.
    const r = try parseProgramText(arena.allocator(),
        \\fn main() -> UInt8 { 1 }
        \\fn other() -> UInt8 { 2 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "decl function"));
}

test "an empty file parses to no declarations" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    // The parser has nothing to object to: that a program needs a `main` is a
    // rule about names, and the resolver reports it.
    const r = try parseProgramText(arena.allocator(), "");
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqualStrings("program decls=0\n", r.dump);
}

test "recovery still bounds an error inside a braced body" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let x = 1 + ;
        \\    2
        \\}
    );
    try testing.expectEqual(@as(u32, 1), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.dump, "add") != null);
}

test "nested conversions parse" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const got = try parseToDump(arena.allocator(), "fn main() -> UInt8 { UInt8(Int64(4)) }");
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, got, "call"));
}

test "an unclosed body is reported and bounded" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { 1 ");
    try testing.expect(r.errors >= 1);
    try testing.expect(r.dump.len > 0);
}

test "a bare block is an expression, not a region the parser cannot read" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let a: UInt8 = {
        \\        let x: UInt8 = 1
        \\        x
        \\    }
        \\    a
        \\}
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.dump, "block") != null);
}

test "an unclosed bare block is reported, not swallowed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let a: UInt8 = {
        \\        1
        \\    a
        \\}
    );
    try testing.expect(r.errors >= 1);
}

test "a malformed statement does not swallow the closing brace" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn main() -> UInt8 {
        \\    let = 1
        \\    2
        \\}
    );
    // The binding has no name, so it is reported; recovery still stops at the
    // brace rather than consuming it and running the body into what follows.
    try testing.expect(r.errors >= 1);
    try testing.expect(std.mem.indexOf(u8, r.dump, "let_decl") != null);
}

test "multiplication binds tighter than addition" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseToDump(arena.allocator(), "1 + 2 * 3");
    const add_at = std.mem.indexOf(u8, got, "add").?;
    const mul_at = std.mem.indexOf(u8, got, "mul").?;
    // The multiplication must be nested under the addition, not beside it.
    try testing.expect(add_at < mul_at);
}

test "addition is left associative" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // 1 - 2 - 3 parses as (1 - 2) - 3, so there are two subs and the deepest
    // literal on the right is 3.
    // Written out, so the extents are the real ones rather than the wrapper's.
    const r = try parseProgramText(arena.allocator(), "fn main() -> UInt8 { 1 - 2 - 3 }");
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "sub"));
    try testing.expect(std.mem.indexOf(u8, r.dump, "int_literal tokens 11..12 \"3\"") != null);
}

test "unary minus binds tighter than multiplication" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseToDump(arena.allocator(), "-2 * 3");
    const mul_at = std.mem.indexOf(u8, got, "mul").?;
    const neg_at = std.mem.indexOf(u8, got, "negate").?;
    try testing.expect(mul_at < neg_at);
}

test "grouping survives into the tree" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseToDump(arena.allocator(), "(1 + 2) * 3");
    try testing.expect(std.mem.indexOf(u8, got, "grouped") != null);
}

test "logical operators bind looser than comparison, and `!` tighter than both" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // `a < 2 && a > 0` groups the comparisons first; `!true && false` is
    // `(!true) && false`; and the whole thing is `(&&) || (&&)`.
    const got = try parseProgramText(gpa,
        \\fn main() -> UInt8 {
        \\    let a = 1;
        \\    let ok = a < 2 && a > 0 || !true && false;
        \\    if ok { 1 } else { 0 }
        \\}
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "logical_or") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "logical_and") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "not") != null);
}

test "bitwise operators associate left and preserve their precedence" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "t.lin", .text = "fn f() -> Bool { a | b | c & d & e + f * g == h }" };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const equal = ast.blockOf(ast.declBody(node.DeclId.at(0))).tail;
    try testing.expectEqual(Expr.Tag.eq, ast.exprTag(equal));
    const or_outer = ast.binary(ast.binary(equal).lhs);
    try testing.expectEqual(Expr.Tag.bit_or, ast.exprTag(ast.binary(equal).lhs));
    try testing.expectEqual(Expr.Tag.bit_or, ast.exprTag(or_outer.lhs));
    try testing.expectEqual(Expr.Tag.bit_and, ast.exprTag(or_outer.rhs));
    const and_outer = ast.binary(or_outer.rhs);
    try testing.expectEqual(Expr.Tag.bit_and, ast.exprTag(and_outer.lhs));
    try testing.expectEqual(Expr.Tag.add, ast.exprTag(and_outer.rhs));
    try testing.expectEqual(Expr.Tag.mul, ast.exprTag(ast.binary(and_outer.rhs).rhs));
}

test "a binding and a tail" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseToDump(arena.allocator(), "let x = 42;\nx");
    try testing.expect(std.mem.indexOf(u8, got, "let_decl") != null);
    try testing.expect(std.mem.indexOf(u8, got, "name_ref") != null);
    try testing.expect(std.mem.startsWith(u8, got, "program decls="));
}

test "several bindings before the tail" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseToDump(arena.allocator(), "let x = 1;\nlet y = 2;\nx + y");
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, got, "let_decl"));
    try testing.expect(std.mem.indexOf(u8, got, "add") != null);
}

/// The parser is total: it never fails, always returns a complete tree, and
/// always terminates. The last is the one a generator tests best -- a recovery
/// that consumes nothing loops forever, and no assertion catches that.
fn fuzzTotality(_: void, smith: *std.testing.Smith) anyerror!void {
    var buf: [256]u8 = undefined;
    const len = smith.slice(&buf);

    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const source: Source = .{ .path = "fuzz.lin", .text = buf[0..len] };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);

    // A tree always exists, however broken the input was, and every body it
    // does contain is a block.
    for (0..ast.declCount()) |i| {
        const body = ast.declBody(node.DeclId.at(@intCast(i)));
        if (body == ExprId.none) continue;
        try std.testing.expectEqual(node.Expr.Tag.block, ast.exprTag(body));
    }
}

test "fuzz: parsing any input terminates and yields a tree" {
    // Every input this property has ever failed on, replayed before any
    // new one is tried -- so a crash the fuzzer found once cannot come
    // back unnoticed, and a search starts where the last one got to.
    try std.testing.fuzz({}, fuzzTotality, .{ .corpus = @import("fuzz_corpus").parser });
}

test "every input the fuzzer found for this still passes" {
    // Replayed here as well as handed to the fuzzer, because the two run at
    // different times: a search runs nightly and on a push, and this runs
    // whenever anyone builds. A regression that only fails in CI is one
    // somebody finds after they have moved on.
    for (@import("fuzz_corpus").parser) |input| {
        var smith: std.testing.Smith = .{ .in = input };
        try fuzzTotality({}, &smith);
    }
}

test "a token that starts no expression does not stall the sequence" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // `)` may end an expression, so the recovery that looks for such a token
    // finds it immediately and consumes nothing. The loop over statements has
    // to step over it, or it re-parses the same token forever -- the parser
    // never fails, so nothing else will.
    //
    // A regression here does not fail: it hangs.
    for ([_][]const u8{
        "fn main() -> UInt8 { ) 0 }",
        "fn main() -> UInt8 { ; ; 0 }",
        "fn main() -> UInt8 { ) ) ) 0 }",
    }) |text| {
        const parsed = try parseWithDiagnostics(arena.allocator(), text);
        try testing.expect(parsed.dump.len > 0);
    }
}

test "a program may end without a tail" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseToDump(arena.allocator(), "let x = 1;\n");
    try testing.expect(std.mem.indexOf(u8, got, "program decls=1") != null);
    try testing.expect(std.mem.indexOf(u8, got, "let_decl") != null);
}

test "empty input is an empty program" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseProgramText(arena.allocator(), "");
    try testing.expectEqualStrings("program decls=0\n", r.dump);
}

test "comments do not reach the tree" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseToDump(arena.allocator(), "let x = 1; // note\nx");
    try testing.expect(std.mem.indexOf(u8, got, "comment") == null);
}

test "a binding is one production whether or not it is mutable" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const immutable = try parseWithDiagnostics(gpa, "fn main() -> UInt8 { let x: UInt8 = 1; x }");
    const mutable = try parseWithDiagnostics(gpa, "fn main() -> UInt8 { var x: UInt8 = 1; x }");
    try testing.expectEqual(@as(u32, 0), immutable.errors);
    try testing.expectEqual(@as(u32, 0), mutable.errors);
    // The two differ only in the keyword, so the trees are the same shape.
    try testing.expectEqualStrings(immutable.dump, mutable.dump);
}

test "a while holds its condition and its body" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { while false { } 0 }");
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.dump, "while_") != null);
}

test "an assignment does not chain" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const one = try parseWithDiagnostics(gpa, "fn main() -> UInt8 { var x: UInt8 = 1; x = 2; x }");
    try testing.expectEqual(@as(u32, 0), one.errors);
    try testing.expect(std.mem.indexOf(u8, one.dump, "assign") != null);

    // Its value is Unit, so a second `=` would be assigning Unit. Rejected by
    // the grammar rather than left for the checker to explain.
    const chained = try parseWithDiagnostics(gpa, "fn main() -> UInt8 { var x: UInt8 = 1; var y: UInt8 = 2; x = y = 3; x }");
    try testing.expect(chained.errors > 0);
}

test "a program is a list of declarations" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn helper() -> UInt8 { 1 }
        \\fn main() -> UInt8 { 2 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "decl function"));
}

test "parameters are named, typed and carry a convention" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn f(a: UInt8, read b: Int64) -> UInt8 { a }
        \\fn main() -> UInt8 { f(1, 2) }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    // `read` is the default, so writing it changes nothing about the tree.
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "param read"));
}

test "a parameter's default dumps as its child" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn f(a: UInt8 = 1) -> UInt8 { a }
        \\fn main() -> UInt8 { f(1) }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    // The default nests under the parameter it belongs to, one level deeper
    // than the parameter line itself.
    try testing.expect(std.mem.indexOf(
        u8,
        r.dump,
        "param read \"a\" : UInt8\n      expr %0 int_literal tokens 7..8 \"1\"\n",
    ) != null);
}

test "a default on an `inout` parameter is refused" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa, "fn f(inout a: UInt8 = 1) -> UInt8 { a }");
    try testing.expectEqualSlices(?Code, &.{.s_default}, codes);
}

test "a default on a `sink` parameter is kept" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa, "fn f(sink a: UInt8 = 1) -> UInt8 { a }");
    try testing.expectEqualSlices(?Code, &.{}, codes);
}

test "a defaulted parameter followed by an undefaulted one is refused" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa, "fn f(a: UInt8 = 1, b: UInt8) -> UInt8 { a }");
    try testing.expectEqualSlices(?Code, &.{.s_default}, codes);
}

test "one gap after a default reports once, however many parameters follow it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa, "fn f(a: UInt8 = 1, b: UInt8, c: UInt8) -> UInt8 { a }");
    try testing.expectEqualSlices(?Code, &.{.s_default}, codes);
}

test "a default with no expression recovers with an error node" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const r = try parseWithDiagnostics(gpa, "fn f(a: UInt8 = ) -> UInt8 { a }");
    try testing.expect(r.errors > 0);
    try testing.expect(std.mem.indexOf(u8, r.dump, "err") != null);
}

test "a call holds its callee and its arguments" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { f(1, 2) }");
    try testing.expect(std.mem.indexOf(u8, r.dump, "call") != null);
    // The callee and both arguments are children of the call.
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "name_ref"));
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "int_literal"));
}

test "a named argument dumps the parameter it names" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { f(a: 1, b: 2) }");
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.dump, "name \"a\"") != null);
    try testing.expect(std.mem.indexOf(u8, r.dump, "name \"b\"") != null);
}

test "a positional argument dumps no name" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { f(1, b: 2) }");
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "name \""));
    try testing.expect(std.mem.indexOf(u8, r.dump, "name \"b\"") != null);
}

test "a positional argument after a named one is refused" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa, "fn main() -> UInt8 { f(b: 2, 1) }");
    try testing.expectEqualSlices(?Code, &.{.s_args}, codes);

    // The call is still complete: both arguments were parsed and appended,
    // per the infallible frontend.
    const r = try parseWithDiagnostics(gpa, "fn main() -> UInt8 { f(b: 2, 1) }");
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "int_literal"));
}

test "a named argument with no value is an error node, and reports once" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const r = try parseWithDiagnostics(gpa, "fn main() -> UInt8 { f(x:) }");
    try testing.expectEqual(@as(u32, 1), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.dump, "name \"x\"") != null);
    try testing.expect(std.mem.indexOf(u8, r.dump, "err") != null);
}

test "a dotted path is never read as an argument's name" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // `a.b` is a field access, not a bare identifier, so the lookahead
    // declines it: the argument is positional, `3` is left unparsed, and the
    // call and its enclosing block each report the token they expected and
    // did not find -- the same recovery any call missing a comma already
    // gets, undisturbed by this feature.
    const r = try parseWithDiagnostics(gpa, "fn main() -> UInt8 { f(a.b: 3) }");
    const codes = try codesOf(gpa, "fn main() -> UInt8 { f(a.b: 3) }");
    try testing.expectEqualSlices(?Code, &.{ .s_paren, .s_separator }, codes);
    try testing.expectEqual(@as(usize, 0), std.mem.count(u8, r.dump, "name \""));
}

test "a name without a call is still a name" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseWithDiagnostics(arena.allocator(), "fn main() -> UInt8 { let x: UInt8 = 1; x }");
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expect(std.mem.indexOf(u8, r.dump, "call") == null);
}

test "a malformed parameter list still yields a tree" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // The parser has no error path: this reports and keeps going, and the
    // declaration after it is still parsed.
    const r = try parseWithDiagnostics(arena.allocator(),
        \\fn f(a: ) -> UInt8 { 1 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(r.errors > 0);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "decl "));
}

test "a stray region between declarations is reported once" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // Recovery skips to the next declaration rather than the next token, or a
    // run of rubbish reports once per token it contains.
    const r = try parseWithDiagnostics(arena.allocator(),
        \\1 + 2 * 3
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 1), r.errors);
}

test "an enum is a declaration beside a function" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseProgramText(arena.allocator(),
        \\enum Colour { Red, Green, Blue }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "decl enum_"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "decl function"));
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, r.dump, "variant "));
}

test "a variant carries a type" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseProgramText(arena.allocator(),
        \\enum Shape { Circle(UInt8), Square }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "variant "));

    // Printed only where one was written, so a fieldless enum's tree reads
    // exactly as it did before payloads existed.
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "variant \"Circle\" : UInt8"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "variant \"Square\"\n"));
}

test "a variant with no closing paren still yields a tree" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseProgramText(arena.allocator(), "enum E { A(UInt8 }\nfn main() -> UInt8 { 0 }");
    try testing.expect(r.errors > 0);
    try testing.expect(std.mem.indexOf(u8, r.dump, "decl enum_") != null);
}

test "a variant is constructed by calling it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // `Shape.Circle(3)` is a call whose callee selects the variant, which is
    // the shape a call already has -- so nothing new reaches the tree. Which
    // of a field and a variant `Shape.Circle` is, the parser does not decide.
    const r = try parseProgramText(arena.allocator(),
        \\enum Shape { Circle(UInt8) }
        \\fn main() -> UInt8 { let _: Shape = Shape.Circle(3); 0 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "call"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "expr %1 field"));
}

test "a pattern binds what its variant carries" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // A pattern with binders is a call too: the variant is the callee and the
    // binders are the arguments.
    const r = try parseProgramText(arena.allocator(),
        \\enum Shape { Circle(UInt8), Square }
        \\fn main() -> UInt8 { match Shape.Square { Circle(n) => n, Square => 0 } }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "match_"));
}

test "a trailing comma in a variant list is accepted" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseProgramText(arena.allocator(),
        \\enum Colour { Red, Green, }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "variant "));
}

test "a malformed variant list still yields a tree" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // The parser has no error path: it reports and the declaration after it is
    // still parsed.
    const r = try parseProgramText(arena.allocator(),
        \\enum E { , }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(r.errors > 0);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "decl "));
}

test "a struct is a declaration beside a function and an enum" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseProgramText(arena.allocator(),
        \\struct Point { x: UInt8, y: UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, r.dump, "decl struct_"));
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, r.dump, "field "));
}

test "a malformed field list still yields a tree" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const r = try parseProgramText(arena.allocator(), "struct P { , }\nfn main() -> UInt8 { 0 }");
    try testing.expect(r.errors > 0);
    try testing.expect(std.mem.indexOf(u8, r.dump, "decl ") != null);
}

test "a trailing comma in a field list is accepted" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    // A field list is edited a line at a time, and the last line is not
    // special -- the same reason a variant list allows one.
    const r = try parseProgramText(arena.allocator(),
        \\struct Point { x: UInt8, y: UInt8, }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), r.errors);
}

test "an import records its path, and its name is the last element or the alias" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // Readers coming from Java or C# expect `util.hash` to name something
    // inside a package `util`. It does not: the dots are path separators, and
    // nothing called `util` is introduced here or loaded at all.
    const got = try parseProgramText(gpa,
        \\import util.hash;
        \\import crypto.hash as ch;
        \\fn main() -> UInt8 { 1 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl import_ \"hash\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl import_ \"ch\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "path util hash") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "path crypto hash") != null);
}

test "a file ending after an import is parsed beside a longer file" {
    // The first file's last line is ended by its own `eof`, and the next
    // significant token is the second file's, past a comment longer than the
    // whole first file. Reading that token against the first file's text is
    // what the continuation note must never do.
    const gpa = testing.allocator;
    var arena = std.heap.ArenaAllocator.init(gpa);
    defer arena.deinit();
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(gpa);
    const files = [_]ParsedFile{
        .{ .file = .from(0), .source = .{ .path = "a.lin", .text = "import b\n" } },
        .{ .file = .from(1), .source = .{ .path = "b.lin", .text = "// The value this module offers, which the file above imports.\npub fn value() -> UInt8 {\n    let doubled = 2\n    doubled\n}\n" } },
    };
    var modules = Modules.init(gpa, &sink, &interner);
    defer modules.deinit();
    _ = try modules.add(&files);
    var ast = try modules.finish();
    defer ast.deinit(gpa);
    try testing.expectEqual(@as(u32, 2), ast.declCount());
    try testing.expectEqual(@as(usize, 0), sink.items().len);
}

test "a malformed import is diagnosed and the file keeps parsing" {
    // The parser has no error path: what follows a broken import must still
    // become declarations, or one typo would hide the rest of the file.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\import util.;
        \\fn main() -> UInt8 { 1 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "`pub` prefixes a declaration and reaches its text" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\pub fn f() -> UInt8 { 1 }
        \\pub struct S { x: UInt8 }
        \\pub enum E { A }
        \\fn main() -> UInt8 { 1 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl pub function \"f\" tokens 0..") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl pub struct_ \"S\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl pub enum_ \"E\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "`internal` prefixes a declaration and an inherent member" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\internal fn make(value: UInt8) -> Token { .{ value = value } }
        \\internal struct Token { value: UInt8 }
        \\internal let zero: UInt8 = 0
        \\struct Box { value: UInt8 }
        \\impl Box { internal fn value(self: Box) -> UInt8 { self.value } }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl internal function \"make\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl internal struct_ \"Token\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl internal constant \"zero\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl internal function \"value\"") != null);
}

test "`internal` is refused where a declaration has no independent visibility" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const implemented = try parseProgramText(gpa,
        \\struct Token { value: UInt8 }
        \\internal impl Token {}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(implemented.errors > 0);

    const derived = try parseProgramText(gpa,
        \\struct Token { value: UInt8 }
        \\internal derive Display for Token
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(derived.errors > 0);

    const tested = try parseProgramText(gpa,
        \\internal test "token works" {}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(tested.errors > 0);
}

test "a `pub` that prefixes nothing is diagnosed once" {
    // Recovery has to know `pub` begins a declaration, or a stray one would be
    // skipped past and the declaration after it swallowed with it.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\pub ;
        \\fn main() -> UInt8 { 1 }
    );
    try testing.expectEqual(@as(u32, 1), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "a match arm may be a block, and holds more than one statement" {
    // No arm could hold two statements before this, which is a gap that
    // predates ownership -- an `if` arm was already a block.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\enum Colour { Red, Green }
        \\fn main() -> UInt8 {
        \\    let c: Colour = .Red;
        \\    match c {
        \\        Red => { let a = 1; a + 1 },
        \\        Green => 3,
        \\    }
        \\}
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "an empty arm body is a block with nothing in it" {
    // The arm this stage exists to write: `Forged(_) => {}` releases a linear
    // value by taking it apart and doing nothing with the parts.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\enum Colour { Red, Green }
        \\fn ignore(c: Colour) {
        \\    match c {
        \\        Red => {},
        \\        Green => {},
        \\    }
        \\}
        \\fn main() -> UInt8 { ignore(.Red); 1 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "block") != null);
}

test "a trailing comma after the last arm is optional and allowed" {
    // The separator between arms is required; the one after the last is not.
    // That is the rule every other delimited list follows, and it is what lets
    // the trailing comma mean something -- a marker only carries a choice
    // where both spellings are legal.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const without = try parseProgramText(gpa,
        \\enum Colour { Red, Green }
        \\fn main() -> UInt8 { let c: Colour = .Red; match c { Red => { 1 }, Green => { 2 } } }
    );
    const with = try parseProgramText(gpa,
        \\enum Colour { Red, Green }
        \\fn main() -> UInt8 { let c: Colour = .Red; match c { Red => { 1 }, Green => { 2 }, } }
    );
    try testing.expectEqual(@as(u32, 0), without.errors);
    try testing.expectEqual(@as(u32, 0), with.errors);
    // Node ids are handed out in parse order, so the same shape numbers the
    // same way. Token ranges differ because the two texts differ by a comma,
    // and comparing those would be comparing the inputs.
    try testing.expectEqualStrings(
        try withoutTokenRanges(gpa, without.dump),
        try withoutTokenRanges(gpa, with.dump),
    );
}

test "a missing comma between arms is diagnosed" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\enum Colour { Red, Green }
        \\fn weigh(c: Colour) -> UInt8 {
        \\    match c {
        \\        Red => { 1 }
        \\        Green => 2,
        \\    }
        \\}
        \\fn main() -> UInt8 { weigh(.Red) }
    );
    try testing.expectEqual(@as(u32, 1), got.errors);
}

test "the comma after the last arm is optional" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\enum Colour { Red, Green }
        \\fn weigh(c: Colour) -> UInt8 {
        \\    match c {
        \\        Red => { 1 },
        \\        Green => 2
        \\    }
        \\}
        \\fn main() -> UInt8 { weigh(.Red) }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
}

/// A dump with every ` tokens N..M` removed, for comparing two trees whose
/// sources differ in length.
fn withoutTokenRanges(gpa: std.mem.Allocator, dump: []const u8) ![]const u8 {
    var out: std.ArrayList(u8) = .empty;
    var rest = dump;
    while (std.mem.indexOf(u8, rest, " tokens ")) |at| {
        try out.appendSlice(gpa, rest[0..at]);
        const after = rest[at + " tokens ".len ..];
        const end = std.mem.indexOfAny(u8, after, " \n") orelse after.len;
        rest = after[end..];
    }
    try out.appendSlice(gpa, rest);
    return out.items;
}

test "an unclosed arm block is diagnosed and the file keeps parsing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\enum Colour { Red }
        \\fn main() -> UInt8 { let c: Colour = .Red; match c { Red => { 1 } }
    );
    try testing.expect(got.errors > 0);
}

test "`sink` is a convention beside `read` and `inout`" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\fn release(sink n: UInt8) {}
        \\fn main() -> UInt8 { release(1); 2 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a declaration takes type parameters" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // On all three declaration forms, with bounds, and with a trailing comma
    // for the reason a field list allows one: a list is edited a line at a
    // time and the last line is not special.
    const got = try parseProgramText(gpa,
        \\enum Holder[T] { Empty(T) }
        \\struct Pair[A, B: Copyable,] { x: A, y: B }
        \\fn main() -> UInt8 { 1 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "type param \"T\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "type param \"B\" : Copyable") != null);
}

test "general trailing where clauses are parsed on every generic declaration kind" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\struct Box[T] where T: Copyable { value: T }
        \\enum Maybe[T] where T: Copyable { None, Some(T) }
        \\trait Convert[T] where T: Copyable { fn convert(value: T) -> T }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, got.dump, "where T : Copyable"));
}

test "default implementation parses its generic head and members" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Source {}
        \\trait Query { type Item }
        \\default impl[T: Source] Query for T {
        \\    type Item = T
        \\    fn value(self: T) -> T { self }
        \\}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl impl_ \"T\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "default implementation modifier belongs to its declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{
        .path = "defaults.lin",
        .text =
        \\default impl[T: Source] Query for T where T: Copyable { type Item = T }
        \\impl Query for Item { type Item = UInt8 }
        ,
    };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);

    var defaults: usize = 0;
    var ordinary: usize = 0;
    for (0..ast.declCount()) |i| {
        const id = node.DeclId.at(@intCast(i));
        if (ast.declTag(id) != .impl_) {
            try testing.expect(!ast.declIsDefault(id));
            continue;
        }
        if (ast.declIsDefault(id)) {
            defaults += 1;
            try testing.expectEqualStrings("default", ast.tokenText(ast.declTokens(id).start));
            try testing.expectEqual(@as(usize, 1), ast.declTypeParams(id).len);
            try testing.expectEqual(@as(usize, 1), ast.declWherePredicates(id).len);
        } else ordinary += 1;
    }
    try testing.expectEqual(@as(usize, 1), defaults);
    try testing.expectEqual(@as(usize, 1), ordinary);
}

test "a type parameter default is kept by a function, a struct, an enum and an alias and refused elsewhere" {
    const kept = [_][]const u8{
        "struct Shelf[T, A: Allocator = SystemAllocator] { items: Vec[T, A] }",
        "enum Choice[T, E = Str] { Some(T), Else(E) }",
        "alias Rack[T, A: Allocator = mem.SystemAllocator] = Shelf[T, A]",
        "fn first[T = UInt8](sink value: T = 1) -> T { value }",
    };
    for (kept) |declaration| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const source = try std.fmt.allocPrint(arena.allocator(), "{s}\nfn main() -> UInt8 {{ 0 }}\n", .{declaration});
        const got = try parseProgramText(arena.allocator(), source);
        try testing.expectEqual(@as(u32, 0), got.errors);
        try testing.expect(std.mem.indexOf(u8, got.dump, " = ") != null);
    }
    const refused = [_][]const u8{
        "trait Source[T = UInt8] { fn next(self: Self) -> T }",
        "impl[T = UInt8] Shelf[T] {}",
        "struct Pair[A = UInt8, B] { a: A, b: B }",
        "struct Pair[A, B = A] { a: A, b: B }",
    };
    for (refused) |declaration| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const source = try std.fmt.allocPrint(arena.allocator(), "{s}\nfn main() -> UInt8 {{ 0 }}\n", .{declaration});
        const got = try parseProgramText(arena.allocator(), source);
        try testing.expectEqual(@as(u32, 1), got.errors);
    }
}

test "default implementation modifier refuses other declaration forms and recovers" {
    const invalid = [_][]const u8{
        "default fn rejected() -> UInt8 { 0 }",
        "default struct Rejected {}",
        "default trait Rejected {}",
        "default impl[T] T {}",
        "default impl[T] Query for T via value",
        "default template impl Query {}",
        "template default impl Query {}",
        "default derive Query for Item",
        "default default impl[T] Query for T {}",
        "pub default impl[T] Query for T {}",
        "linear default impl[T] Query for T {}",
        "test default impl[T] Query for T {}",
    };
    for (invalid) |declaration| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const source = try std.fmt.allocPrint(arena.allocator(), "{s}\nfn main() -> UInt8 {{ 0 }}\n", .{declaration});
        const got = try parseProgramText(arena.allocator(), source);
        try testing.expect(got.errors > 0);
        try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
    }
}

test "a structural template is a distinct impl-shaped declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Marker {}
        \\template impl Marker {}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl template_impl \"Marker\"") != null);
}

test "Unit is only an implementation head" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\struct Item {}
        \\impl () for Item {}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "qualified trait references parse in every trait position" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Child: protocol.Parent {}
        \\template impl protocol.Marker {}
        \\@derive(protocol.Marker)
        \\struct Item {}
        \\impl protocol.Parent for Item {}
        \\fn accepts[T: protocol.Parent](value: T) where T: protocol.Parent {}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "parser records structural reflection" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Fold { fn fold(self: Self) -> UInt8 }
        \\template impl Fold {
        \\    fn fold(self: Self) -> UInt8 {
        \\        match read self {
        \\            reflect.case => {
        \\                var total: UInt8 = 0
        \\                for component in reflect.components.reversed {
        \\                    total = total + component.of(self)
        \\                }
        \\                total
        \\            }
        \\        }
        \\    }
        \\}
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, got.dump, "reflection_root"));
    try testing.expect(std.mem.indexOf(u8, got.dump, "\"case\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "\"components\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "\"reversed\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "\"of\"") != null);
}

test "a standalone derive is refused with the attribute that requests it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const text =
        \\struct Mark[T] { value: T }
        \\
        \\derive[U: Debug + Copyable] Debug for Mark[U]
        \\fn main() -> UInt8 { 0 }
    ;
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);

    try testing.expectEqual(@as(usize, 1), sink.items().len);
    const refused = sink.items()[0];
    try testing.expectEqual(@as(?Code, .s_derive), refused.code);
    try testing.expectEqualStrings("write `@derive(Debug where T: Debug + Copyable)` above `struct Mark`", refused.primaryLabel().?.message);
    try testing.expectEqual(@as(usize, 1), refused.fixes.len);
    try testing.expectEqual(@import("../diagnostics/diagnostic.zig").FixKind.attached_derive, refused.fixes[0].kind);
    // The request is no declaration of its own, and no type carries it.
    for (0..ast.declCount()) |i| try testing.expectEqual(@as(u32, 0), ast.attachedDeriveTraitRange(node.DeclId.at(@intCast(i))).len());

    // Applied, the fix writes the attribute above the type and removes the
    // request's line.
    var fixed: std.ArrayList(u8) = .empty;
    var at: usize = 0;
    const edits = try gpa.dupe(Edit, refused.fixes[0].edits);
    std.mem.sort(Edit, edits, {}, struct {
        fn before(_: void, left: Edit, right: Edit) bool {
            return left.span.start < right.span.start;
        }
    }.before);
    for (edits) |edit| {
        try fixed.appendSlice(gpa, text[at..edit.span.start]);
        try fixed.appendSlice(gpa, edit.text);
        at = edit.span.end;
    }
    try fixed.appendSlice(gpa, text[at..]);
    try testing.expectEqualStrings(
        \\@derive(Debug where T: Debug + Copyable)
        \\struct Mark[T] { value: T }
        \\
        \\fn main() -> UInt8 { 0 }
    , fixed.items);
}

test "a standalone length family offers its attached derive" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const helps = try helpsOf(arena.allocator(),
        \\struct Readings[let n: UInt64] { values: [UInt8; n] }
        \\derive[let count: UInt64] Equatable for Readings[count]
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(usize, 1), helps.len);
    try testing.expectEqualStrings("write `@derive(Equatable)` above `struct Readings`", helps[0]);
}

test "a standalone length family preserves its recovered derive" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "t.lin", .text =
        \\struct Readings[let n: UInt64] { values: [UInt8; n] }
        \\derive[let count: UInt64] Equatable for Readings[count]
        \\fn main() -> UInt8 { 0 }
    };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 1), sink.items().len);
    try testing.expectEqual(@as(?Code, .s_derive), sink.items()[0].code);
    try testing.expectEqual(@as(usize, 1), ast.derive_traits.len);
    try testing.expectEqual(node.DeriveClause.Kind.inferred, ast.derive_traits[0].clause.kind);
}

test "a standalone derive's help writes the attribute for each form it took" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const helps = try helpsOf(gpa,
        \\struct Point { x: UInt8 }
        \\struct Mark[T: Copyable] { value: T }
        \\derive (Equatable, Debug) for Point
        \\derive Score for Mark[UInt8]
        \\derive[A: Copyable] Debug for Mark[A]
        \\derive[A] Count[A] for Point
        \\derive Equatable for Elsewhere
        \\derive[A: Copyable + Equatable] Equatable for Mark[A] where A: Copyable + Hash
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(usize, 6), helps.len);
    try testing.expectEqualStrings("write `@derive(Equatable, Debug)` above `struct Point`", helps[0]);
    try testing.expectEqualStrings("write `@derive(Score for Mark[UInt8])` above `struct Mark`", helps[1]);
    // A bound the type's declaration writes already is no environment.
    try testing.expectEqualStrings("write `@derive(Debug)` above `struct Mark`", helps[2]);
    // A parameter only the trait's argument names is a binder.
    try testing.expectEqualStrings("write `@derive[A](Count[A])` above `struct Point`", helps[3]);
    try testing.expectEqualStrings("write `@derive(Equatable)` above the declaration of `Elsewhere`", helps[4]);
    // Each bound the declaration writes is left out on its own, wherever the
    // request writes it.
    try testing.expectEqualStrings("write `@derive(Equatable where T: Equatable, T: Hash)` above `struct Mark`", helps[5]);
}

test "a derive item's clause parses after its traits" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const text =
        \\trait Inspect {}
        \\trait Lookup[T] {}
        \\template impl Inspect
        \\where reflect.components: Inspect + Lookup[UInt64]
        \\{}
        \\@derive(Inspect, Lookup[UInt64] where T: Inspect + Lookup[UInt64],)
        \\@derive(Inspect for Box[UInt8])
        \\struct Box[T] { value: T }
        \\fn main() -> UInt8 { 0 }
    ;
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    const tokens = try tokenize(arena.allocator(), &source, .from(0), &sink, &interner);
    const ast = try parse(arena.allocator(), &source, .from(0), tokens, &sink);

    try testing.expectEqual(@as(u32, 0), sink.error_count);
    try testing.expectEqual(@as(usize, 1), ast.template_requirements.len);
    try testing.expectEqual(@as(usize, 3), ast.derive_traits.len);
    const requirement = ast.template_requirements[0];
    try testing.expectEqual(node.TemplateRequirement.Kind.components, requirement.kind);
    try testing.expectEqual(@as(usize, 2), ast.boundsIn(requirement.bounds).len);

    for (ast.derive_traits[0..2]) |entry| {
        try testing.expectEqual(node.DeriveClause.Kind.environment, entry.clause.kind);
        try testing.expectEqual(@as(u32, 1), entry.clause.where_predicates.len());
    }
    try testing.expectEqual(ast.derive_traits[0].clause.keyword, ast.derive_traits[1].clause.keyword);
    const application = ast.derive_traits[2].clause;
    try testing.expectEqual(node.DeriveClause.Kind.application, application.kind);
    try testing.expectEqualStrings("Box", ast.tokenText(application.head.name));
    try testing.expectEqual(@as(u32, 1), application.head.args.len());
}

test "structural supertrait requirement parses as derived evidence" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const text =
        \\trait Base {}
        \\trait Law: Base {}
        \\template impl Law where reflect.supertraits: derived {}
        \\fn main() -> UInt8 { 0 }
    ;
    const source: Source = .{ .path = "t.lin", .text = text };
    var sink = Sink.init(arena.allocator());
    var interner: Interner = .empty;
    const tokens = try tokenize(arena.allocator(), &source, .from(0), &sink, &interner);
    const ast = try parse(arena.allocator(), &source, .from(0), tokens, &sink);

    try testing.expectEqual(@as(u32, 0), sink.error_count);
    try testing.expectEqual(@as(usize, 1), ast.template_requirements.len);
    const requirement = ast.template_requirements[0];
    try testing.expectEqual(node.TemplateRequirement.Kind.derived_supertraits, requirement.kind);
    try testing.expectEqualStrings("supertraits", ast.tokenText(requirement.selector));
    try testing.expectEqual(@as(u32, 0), requirement.bounds.len());
}

test "malformed structural source recovers at the next declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Inspect {}
        \\template impl Inspect where reflect.components Inspect {}
        \\@derive(Inspect, for Missing
        \\struct Box {}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl template_impl \"Inspect\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl struct_ \"Box\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "a malformed template component requirement stops at a declaration boundary" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Inspect {}
        \\template impl Inspect where reflect.components fn main() -> UInt8 { 0 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "a callable template component requirement remains a bound" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Inspect {}
        \\template impl Inspect where reflect.components: fn(read value: UInt8) -> UInt8 {}
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
}

test "a missing template component bound stops before a function declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Inspect {}
        \\template impl Inspect where reflect.components:
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "a trailing component bound plus stops before a function declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\trait Inspect {}
        \\template impl Inspect where reflect.components: Inspect + fn main() -> UInt8 { 0 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "an unclosed derive group stops before a contextual newtype declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\derive (Inspect,
        \\type Alias = UInt8
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl newtype \"Alias\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "a derive application named type precedes a contextual newtype declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(),
        \\@derive(Inspect for type)
        \\struct Box {}
        \\type Alias = UInt8
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl struct_ \"Box\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl newtype \"Alias\"") != null);
}

test "source ids retain structural source tables through a module prefix" {
    const gpa = testing.allocator;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    defer interner.deinit(gpa);

    const source: Source = .{
        .path = "source.lin",
        .text =
        \\template impl Inspect where reflect.components: Inspect {}
        \\@derive(Inspect,)
        \\struct Box {}
        \\default impl[T: Inspect] Query for T { type Item = T }
        \\
        ,
    };
    const files = [_]ParsedFile{.{ .file = .from(0), .source = source }};
    var source_modules = Modules.init(gpa, &sink, &interner);
    defer source_modules.deinit();
    _ = try source_modules.add(&files);
    var source_ast = try source_modules.finish();
    defer source_ast.deinit(gpa);

    try testing.expectEqual(@as(usize, 1), source_ast.derive_traits.len);
    try testing.expectEqual(@as(usize, 1), source_ast.template_requirements.len);

    var modules = try Modules.initPrefix(gpa, &sink, &interner, &source_ast);
    defer modules.deinit();
    const prefix = modules.view();
    try expectSourcePrefix(&source_ast, &prefix);
}

test "copying a source prefix releases partial columns on allocation failure" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    defer interner.deinit(gpa);
    const files = [_]ParsedFile{.{
        .file = .from(0),
        .source = .{
            .path = "source.lin",
            .text =
            \\struct Box[T: Copyable] { value: T, }
            \\fn make(input: UInt8) -> Box[UInt8] {
            \\    let value = copy(input)
            \\    .{ value = value }
            \\}
            ,
        },
    }};
    var parsed = Modules.init(gpa, &sink, &interner);
    defer parsed.deinit();
    _ = try parsed.add(&files);
    var source = try parsed.finish();
    defer source.deinit(gpa);
    try testing.expectEqual(@as(u32, 0), sink.error_count);

    const Attempt = struct {
        fn copy(allocator: std.mem.Allocator, diagnostics: *Sink, names: *Interner, ast: *const Ast) !void {
            var copied = try Modules.initPrefix(allocator, diagnostics, names, ast);
            defer copied.deinit();
            const view = copied.view();
            try expectSourcePrefix(ast, &view);
            try testing.expectEqual(ast.tokens.len, copied.tokens.capacity);
            try testing.expectEqual(ast.exprs.len, copied.builder.exprs.capacity);
            try testing.expectEqual(ast.stmts.len, copied.builder.stmts.capacity);
            try testing.expectEqual(ast.decls.len, copied.builder.decls.capacity);
            try testing.expect(ast.tokens.items(.tag).ptr != view.tokens.items(.tag).ptr);
            try testing.expect(ast.exprs.items(.tag).ptr != view.exprs.items(.tag).ptr);
            try testing.expect(ast.stmts.items(.tag).ptr != view.stmts.items(.tag).ptr);
            try testing.expect(ast.decls.items(.tag).ptr != view.decls.items(.tag).ptr);
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, Attempt.copy, .{ &sink, &interner, &source });
}

fn expectSourcePrefix(expected: *const Ast, actual: *const Ast) !void {
    try testing.expect(expected.parts.len <= actual.parts.len);
    try testing.expect(expected.tokens.len <= actual.tokens.len);
    try testing.expect(expected.exprs.len <= actual.exprs.len);
    try testing.expect(expected.stmts.len <= actual.stmts.len);
    try testing.expect(expected.blocks.len <= actual.blocks.len);
    try testing.expect(expected.block_stmts.len <= actual.block_stmts.len);
    try testing.expect(expected.decls.len <= actual.decls.len);
    try testing.expect(expected.params.len <= actual.params.len);
    try testing.expect(expected.type_params.len <= actual.type_params.len);
    try testing.expect(expected.bounds.len <= actual.bounds.len);
    try testing.expect(expected.where_predicates.len <= actual.where_predicates.len);
    try testing.expect(expected.derive_traits.len <= actual.derive_traits.len);
    try testing.expect(expected.annotations.len <= actual.annotations.len);
    try testing.expect(expected.annotation_arguments.len <= actual.annotation_arguments.len);
    try testing.expect(expected.template_requirements.len <= actual.template_requirements.len);
    try testing.expect(expected.type_refs.len <= actual.type_refs.len);
    try testing.expect(expected.callable_types.len <= actual.callable_types.len);
    try testing.expect(expected.lambda_headers.len <= actual.lambda_headers.len);
    try testing.expect(expected.variants.len <= actual.variants.len);
    try testing.expect(expected.fields.len <= actual.fields.len);
    try testing.expect(expected.extra.len <= actual.extra.len);
    try testing.expect(expected.call_names.len <= actual.call_names.len);
    try testing.expect(expected.interpolation_formats.len <= actual.interpolation_formats.len);
    try testing.expect(expected.struct_literal_heads.len <= actual.struct_literal_heads.len);

    for (expected.parts, actual.parts[0..expected.parts.len]) |want, got| {
        try testing.expectEqualDeep(want, got);
        try testing.expect(want.source.ptr == got.source.ptr);
    }
    for (0..expected.tokens.len) |i| {
        try testing.expectEqualDeep(expected.tokens.get(i), actual.tokens.get(i));
    }
    for (0..expected.exprs.len) |i| {
        const want = expected.exprs.get(i);
        const got = actual.exprs.get(i);
        try testing.expectEqual(want.tag, got.tag);
        try testing.expectEqual(want.main_token, got.main_token);
        try testing.expectEqualDeep(want.token_range, got.token_range);
        try testing.expectEqualDeep(want.call_flags, got.call_flags);
        switch (want.tag.payload()) {
            .none => {},
            .unary => try testing.expectEqualDeep(want.data.unary, got.data.unary),
            .binary => try testing.expectEqualDeep(want.data.binary, got.data.binary),
            .conditional => try testing.expectEqualDeep(want.data.conditional, got.data.conditional),
            .call => try testing.expectEqualDeep(want.data.call, got.data.call),
            .interpolation => try testing.expectEqualDeep(want.data.interpolation, got.data.interpolation),
            .lambda => try testing.expectEqualDeep(want.data.lambda, got.data.lambda),
            .block => try testing.expectEqual(want.data.block, got.data.block),
            .range => try testing.expectEqualDeep(want.data.range, got.data.range),
        }
    }
    for (0..expected.stmts.len) |i| {
        try testing.expectEqualDeep(expected.stmts.get(i), actual.stmts.get(i));
    }
    for (0..expected.decls.len) |i| {
        try testing.expectEqualDeep(expected.decls.get(i), actual.decls.get(i));
    }
    try testing.expectEqualDeep(expected.blocks, actual.blocks[0..expected.blocks.len]);
    try testing.expectEqualDeep(expected.block_stmts, actual.block_stmts[0..expected.block_stmts.len]);
    try testing.expectEqualDeep(expected.params, actual.params[0..expected.params.len]);
    try testing.expectEqualDeep(expected.type_params, actual.type_params[0..expected.type_params.len]);
    try testing.expectEqualDeep(expected.bounds, actual.bounds[0..expected.bounds.len]);
    try testing.expectEqualDeep(expected.where_predicates, actual.where_predicates[0..expected.where_predicates.len]);
    try testing.expectEqualDeep(expected.derive_traits, actual.derive_traits[0..expected.derive_traits.len]);
    try testing.expectEqualDeep(expected.annotations, actual.annotations[0..expected.annotations.len]);
    try testing.expectEqualDeep(expected.annotation_arguments, actual.annotation_arguments[0..expected.annotation_arguments.len]);
    try testing.expectEqualDeep(expected.template_requirements, actual.template_requirements[0..expected.template_requirements.len]);
    try testing.expectEqualDeep(expected.type_refs, actual.type_refs[0..expected.type_refs.len]);
    try testing.expectEqualDeep(expected.callable_types, actual.callable_types[0..expected.callable_types.len]);
    try testing.expectEqualDeep(expected.lambda_headers, actual.lambda_headers[0..expected.lambda_headers.len]);
    try testing.expectEqualDeep(expected.variants, actual.variants[0..expected.variants.len]);
    try testing.expectEqualDeep(expected.fields, actual.fields[0..expected.fields.len]);
    try testing.expectEqualDeep(expected.extra, actual.extra[0..expected.extra.len]);
    try testing.expectEqualDeep(expected.call_names, actual.call_names[0..expected.call_names.len]);
    try testing.expectEqualDeep(
        expected.interpolation_formats,
        actual.interpolation_formats[0..expected.interpolation_formats.len],
    );
    try testing.expectEqualDeep(
        expected.struct_literal_heads,
        actual.struct_literal_heads[0..expected.struct_literal_heads.len],
    );
}

test "source ids are a prefix when parsing several modules" {
    const gpa = testing.allocator;
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    defer interner.deinit(gpa);

    const source: Source = .{
        .path = "source.lin",
        .text =
        \\enum Source[T: Copyable] where T: Copyable {
        \\    Value(T),
        \\}
        \\fn build[F: fn(read value: UInt8) -> UInt8](f: F) -> Source[UInt8] where F: Copyable {
        \\    let made: Source[UInt8] = .Value(f(value: 1))
        \\    copy(made)
        \\}
        \\
        ,
    };
    const source_files = [_]ParsedFile{.{ .file = .from(0), .source = source }};
    var source_modules = Modules.init(gpa, &sink, &interner);
    defer source_modules.deinit();
    _ = try source_modules.add(&source_files);
    var source_ast = try source_modules.finish();
    defer source_ast.deinit(gpa);

    try testing.expect(source_ast.tokens.len > 0);
    try testing.expect(source_ast.exprs.len > 0);
    try testing.expect(source_ast.stmts.len > 0);
    try testing.expect(source_ast.blocks.len > 0);
    try testing.expect(source_ast.block_stmts.len > 0);
    try testing.expect(source_ast.decls.len > 0);
    try testing.expect(source_ast.params.len > 0);
    try testing.expect(source_ast.type_params.len > 0);
    try testing.expect(source_ast.bounds.len > 0);
    try testing.expect(source_ast.where_predicates.len > 0);
    try testing.expect(source_ast.type_refs.len > 0);
    try testing.expect(source_ast.callable_types.len > 0);
    try testing.expect(source_ast.variants.len > 0);
    try testing.expect(source_ast.fields.len > 0);
    try testing.expect(source_ast.extra.len > 0);
    try testing.expect(source_ast.call_names.len > 0);

    try testing.expectEqual(Tag.identifier, source_ast.tokenTag(.at(1)));
    try testing.expectEqual(Span{ .start = 5, .end = 11 }, source_ast.tokenSpan(.at(1)));
    try testing.expectEqual(StringId.at(0), source_ast.tokenName(.at(1)));
    try testing.expectEqual(TokenId.at(1), source_ast.declName(.at(0)));
    try testing.expectEqual(TokenId.at(3), source_ast.declTypeParams(.at(0))[0].name);
    try testing.expectEqual(TokenId.at(5), source_ast.bounds[0].named.name);
    try testing.expectEqual(TokenId.at(8), source_ast.declWherePredicates(.at(0))[0].subject.name);
    try testing.expectEqual(TokenId.at(12), source_ast.declVariants(.at(0))[0].name);
    try testing.expectEqual(TokenId.at(14), source_ast.variantFields(source_ast.declVariants(.at(0))[0])[0].written.name);
    try testing.expectEqual(TokenId.at(19), source_ast.declName(.at(1)));
    try testing.expectEqual(TokenId.at(26), source_ast.params[0].name);
    try testing.expectEqual(node.CallableTypeId.at(0), source_ast.bounds[2].callable);
    try testing.expectEqual(TokenId.at(23), source_ast.callable_types[0].at);
    try testing.expectEqual(TokenId.at(31), source_ast.callable_types[0].result.name);
    try testing.expectEqual(TokenId.at(34), source_ast.declParams(.at(1))[0].name);
    try testing.expectEqual(ExprId.at(7), source_ast.declBody(.at(1)));
    try testing.expectEqual(StmtId.at(0), source_ast.blockStmts(source_ast.blockOf(.at(7)))[0]);
    try testing.expectEqual(ExprId.at(4), source_ast.stmtData(.at(0)).init);
    try testing.expectEqual(ExprId.at(6), source_ast.blockOf(.at(7)).tail);
    try testing.expectEqual(ExprId.at(1), source_ast.call(.at(3)).callee);
    try testing.expectEqualSlices(ExprId, &.{ExprId.at(2)}, source_ast.call(.at(3)).args);
    try testing.expectEqualSlices(TokenId, &.{TokenId.at(61)}, source_ast.callNames(.at(3)));
    try testing.expectEqualSlices(ExprId, &.{ ExprId.at(1), ExprId.at(2), ExprId.at(1), ExprId.at(3) }, source_ast.extra);
    try testing.expectEqualSlices(TokenId, &.{ .none, .at(61), .none, .none }, source_ast.call_names);
    try testing.expectEqualDeep(FilePart{
        .file = .from(0),
        .path = source.path,
        .source = source.text,
        .token_start = 0,
        .token_end = 72,
        .decl_start = 0,
        .decl_end = 2,
        .stmt_start = 0,
        .stmt_end = 1,
        .expr_start = 0,
        .expr_end = 8,
    }, source_ast.parts[0]);

    var modules = try Modules.initPrefix(gpa, &sink, &interner, &source_ast);
    defer modules.deinit();

    try testing.expectEqual(source_ast.tokens.len, modules.tokens.len);
    try testing.expectEqual(source_ast.exprs.len, modules.builder.exprs.len);
    try testing.expectEqual(source_ast.stmts.len, modules.builder.stmts.len);
    try testing.expectEqual(source_ast.blocks.len, modules.builder.blocks.items.len);
    try testing.expectEqual(source_ast.block_stmts.len, modules.builder.block_stmts.items.len);
    try testing.expectEqual(source_ast.decls.len, modules.builder.decls.len);
    try testing.expectEqual(source_ast.params.len, modules.builder.params.items.len);
    try testing.expectEqual(source_ast.type_params.len, modules.builder.type_params.items.len);
    try testing.expectEqual(source_ast.bounds.len, modules.builder.bounds.items.len);
    try testing.expectEqual(source_ast.where_predicates.len, modules.builder.where_predicates.items.len);
    try testing.expectEqual(source_ast.derive_traits.len, modules.builder.derive_traits.items.len);
    try testing.expectEqual(source_ast.template_requirements.len, modules.builder.template_requirements.items.len);
    try testing.expectEqual(source_ast.type_refs.len, modules.builder.type_refs.items.len);
    try testing.expectEqual(source_ast.callable_types.len, modules.builder.callable_types.items.len);
    try testing.expectEqual(source_ast.variants.len, modules.builder.variants.items.len);
    try testing.expectEqual(source_ast.fields.len, modules.builder.fields.items.len);
    try testing.expectEqual(source_ast.extra.len, modules.builder.extra.items.len);
    try testing.expectEqual(source_ast.call_names.len, modules.builder.call_names.items.len);
    try testing.expectEqual(source_ast.parts.len, modules.parts.items.len);
    const prefix = modules.view();
    try expectSourcePrefix(&source_ast, &prefix);
    try testing.expect(source_ast.parts.ptr != modules.parts.items.ptr);
    try testing.expect(source_ast.tokens.items(.tag).ptr != modules.tokens.items(.tag).ptr);
    try testing.expect(source_ast.decls.items(.tag).ptr != modules.builder.decls.items(.tag).ptr);
    try testing.expect(source_ast.parts[0].source.ptr == modules.parts.items[0].source.ptr);
    try testing.expect(source_ast.parts[0].path.ptr == modules.parts.items[0].path.ptr);

    const generated: Source = .{ .path = "generated.lin", .text = "fn Generated() -> UInt8 { 1 }\n" };
    const generated_files = [_]ParsedFile{.{ .file = .from(1), .source = generated }};
    _ = try modules.add(&generated_files);
    var expanded = try modules.finish();
    defer expanded.deinit(gpa);

    try testing.expectEqual(@as(u32, 0), sink.error_count);
    try expectSourcePrefix(&source_ast, &expanded);
    try testing.expectEqualDeep(source_ast.parts[0], expanded.parts[0]);
    try testing.expectEqual(Tag.identifier, expanded.tokenTag(.at(1)));
    try testing.expectEqual(Span{ .start = 5, .end = 11 }, expanded.tokenSpan(.at(1)));
    try testing.expectEqual(StringId.at(0), expanded.tokenName(.at(1)));
    try testing.expectEqual(node.DeclId.at(0), node.DeclId.at(expanded.parts[0].decl_start));
    try testing.expectEqual(TokenId.at(1), expanded.declName(.at(0)));
    try testing.expectEqualDeep(FilePart{
        .file = .from(1),
        .path = generated.path,
        .source = generated.text,
        .token_start = 72,
        .token_end = 82,
        .decl_start = 2,
        .decl_end = 3,
        .stmt_start = 1,
        .stmt_end = 1,
        .expr_start = 8,
        .expr_end = 10,
    }, expanded.parts[1]);
    try testing.expectEqual(node.DeclId.at(2), node.DeclId.at(expanded.parts[1].decl_start));
    try testing.expectEqual(TokenId.at(73), expanded.declName(.at(2)));
}

test "a malformed general trailing where clause leaves the following declaration parseable" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\struct Box[T] where T Copyable { value: T }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(got.errors > 0);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl function \"main\"") != null);
}

test "a trailing where clause requires a predicate" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();

    const got = try parseProgramText(arena.allocator(), "fn main() -> UInt8 where { 0 }");
    try testing.expect(got.errors > 0);
}

test "a written type carries its arguments" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // Wherever a type may be written: a field, a variant's payload, a
    // parameter, a return type and an annotation. An argument is a written
    // type in its own right, so a nested one needs no second shape.
    const got = try parseProgramText(gpa,
        \\struct Inner[T] { v: T }
        \\struct Outer[T] { held: Inner[T] }
        \\enum Maybe[T] { None, Some(Inner[T]) }
        \\fn take(a: Inner[UInt8]) -> Inner[UInt8] { a }
        \\fn main() -> UInt8 { let m: Maybe[Inner[UInt8]] = .None; 1 }
    );
    try testing.expect(std.mem.indexOf(u8, got.dump, "field \"held\" : Inner[T]") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "variant \"Some\" : Inner[T]") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "param read \"a\" : Inner[UInt8]") != null);
}

test "borrow and grouped types are valid nested arguments" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const codes = try codesOf(arena.allocator(),
        \\struct Pair[A, B] { first: A, second: B }
        \\fn accept(a: Pair[(), borrow UInt8], b: Pair[(UInt8), ()]) {}
    );
    try testing.expectEqual(@as(usize, 0), codes.len);
}

test "a bound list is names and nothing more" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // Bounds retain their names. Resolution distinguishes a built-in
    // capability from a declared trait.
    const got = try parseProgramText(gpa,
        \\struct Pair[A: Copyable + Weigh] { x: A }
        \\fn main() -> UInt8 { let p: Pair = .{ x = 1 }; p.x }
    );
    try testing.expect(std.mem.indexOf(u8, got.dump, "type param \"A\" : Copyable + Weigh") != null);
}

test "a structural callable is a written type and a bound" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\fn apply[F: fn(read value: UInt8 = 2) -> UInt8](f: F) -> UInt8 { f() }
        \\fn keep(f: fn(read value: UInt8 = 2) -> UInt8) {}
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "fn(read value: UInt8 = 2) -> UInt8") != null);
}

test "a trait declares a type and an implementation settles it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // One form on both sides, told apart by whether anything was settled: the
    // trait's side asks for a type and says nothing about what it is.
    const got = try parseProgramText(gpa,
        \\struct C { x: UInt8 }
        \\trait M { type Item }
        \\impl M for C { type Item = UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl associated_type \"Item\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "settles UInt8") != null);
}

test "a declared type carries bounds, and only on the side that asks" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // The bound list a type parameter takes, read by the same routine, so the
    // `+` chain and the diagnostic for a missing name come with the position
    // rather than being written again for it.
    const asked = try parseProgramText(gpa,
        \\trait I { type X }
        \\trait W { type Y }
        \\trait M { type Item: I + W }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), asked.errors);
    try testing.expect(std.mem.indexOf(u8, asked.dump, "requires I + W") != null);

    // What a settling must satisfy is the trait's to say, so a bound written
    // where one is settled is refused.
    const answered = try parseProgramText(gpa,
        \\struct C { x: UInt8 }
        \\trait M { type Item: Copyable }
        \\impl M for C { type Item: Copyable = UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(answered.errors > 0);
}

test "a trait declares a projection and an implementation gives it a body" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // One header on both sides, told apart by the body: the trait's side is a
    // signature and ends at the line break, and the implementation's holds the
    // path a site becomes.
    const got = try parseProgramText(gpa,
        \\struct C { cells: [UInt8; 2] }
        \\trait I { proj at(inout self: Self, i: UInt64) -> UInt8 }
        \\impl I for C { proj at(inout self: C, i: UInt64) -> UInt8 { self.cells[i] } }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "decl projection \"at\"") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "yields UInt8") != null);
}

test "`proj` is a member only where a name follows it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // Contextual for the reason `type` is: the word binds like any other noun,
    // and a member begins with it only where a name comes next.
    const got = try parseProgramText(gpa,
        \\fn main() -> UInt8 { let proj: UInt8 = 3; proj }
    );
    try testing.expect(std.mem.indexOf(u8, got.dump, "\"proj\" : UInt8") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "projection") == null);
}

test "`type` is a member only where a name follows it" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // The word is not reserved, so it binds like any other noun. A member
    // begins with it only inside a trait's braces or an implementation's, and
    // only where a name comes next.
    const got = try parseProgramText(gpa,
        \\fn main() -> UInt8 { let type: UInt8 = 3; type }
    );
    try testing.expect(std.mem.indexOf(u8, got.dump, "\"type\" : UInt8") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "associated_type") == null);
}

test "a declared type is written on one side and settled on the other" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // A trait that settled one would answer its own question, and which answer
    // the type had would be decided by whichever a reader reached first.
    const asked = try parseProgramText(gpa,
        \\trait M { type Item = UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(asked.errors > 0);

    // An implementation of a trait is where it is settled, and nothing is
    // reported there.
    const answered = try parseProgramText(gpa,
        \\struct C { x: UInt8 }
        \\trait M { type Item }
        \\impl M for C { type Item = UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), answered.errors);
}

test "an inherent impl settles no type, and a settled one takes no `pub`" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // A declared type is a trait's member, so an implementation naming no
    // trait has nothing to settle.
    const inherent = try parseProgramText(gpa,
        \\struct C { x: UInt8 }
        \\impl C { type Item = UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(inherent.errors > 0);

    // What an implementation supplies is the trait's and is reachable wherever
    // the trait is, so `pub` on one would say nothing.
    const exported = try parseProgramText(gpa,
        \\struct C { x: UInt8 }
        \\trait M { type Item }
        \\impl M for C { pub type Item = UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(exported.errors > 0);
}

test "written selections follow applied grouped and chained bases" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const got = try parseProgramText(arena.allocator(),
        \\fn first[T](value: Box[T].Item) -> module.Box[T].Item { panic("unused") }
        \\fn second[T](value: (Box[T]).Item.Next) -> [UInt8; 2].Item { panic("unused") }
        \\fn third[T](value: (fn(read value: T) -> T).Item) {}
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "module.Box[T].Item") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "(Box[T]).Item.Next") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "[UInt8; 2].Item") != null);
}

test "written selection missing member preserves following declarations" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "t.lin", .text =
        \\fn broken[T](value: Box[T].) {}
        \\fn main() -> UInt8 { 0 }
    };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expect(sink.hasErrors());
    const written = ast.params[0].written;
    try testing.expectEqual(node.TypeRef.Kind.selection, written.kind);
    try testing.expect(written.wasWritten());
    try testing.expectEqual(TokenId.none, written.name);
    try testing.expectEqual(Tag.dot, ast.tokenTag(written.dot));
    try testing.expectEqualStrings("Box", ast.tokenText(ast.selectionBase(written).name));
    try testing.expectEqualStrings("Box[T].", source.text[ast.writtenSpan(written).start..ast.writtenSpan(written).end]);
    try testing.expectEqual(@as(usize, 2), ast.decls.len);
}

test "written selection height includes its completed base" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var source: std.ArrayList(u8) = .empty;
    try source.appendSlice(gpa, "fn consume(value: ");
    for (0..max_nesting / 2) |_| try source.appendSlice(gpa, "Box[");
    try source.appendSlice(gpa, "UInt8");
    for (0..max_nesting / 2) |_| try source.append(gpa, ']');
    for (0..max_nesting / 2 + 1) |_| try source.appendSlice(gpa, ".Item");
    try source.appendSlice(gpa, ") {}\nfn main() -> UInt8 { 0 }");
    const codes = try codesOf(gpa, source.items);
    const found = for (codes) |code| {
        if (code == .s_nesting) break true;
    } else false;
    try testing.expect(found);
}

test "a settled reference is a written type" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // `Self.Item` is read where any type may be written, and the whole run of
    // names is recorded. What it names is a question about names, asked where
    // every other one is.
    const got = try parseProgramText(gpa,
        \\trait M { type Item, fn of(s: Self) -> Self.Item }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(std.mem.indexOf(u8, got.dump, "returns Self.Item") != null);
}

test "a test is named by a string and has a function's result and body" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const plain = try parseProgramText(gpa,
        \\test "a thing holds" -> Result[(), IoError] { return .Ok(()) }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), plain.errors);

    // `test` followed by anything but a string is not a test.
    const declared = try parseProgramText(gpa,
        \\test fn a_thing_holds() -> Result[(), IoError] { return .Ok(()) }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 1), declared.errors);

    // The compiler writes the only call to a test, so `pub` exports a name no
    // import can reach -- a modifier saying nothing, which is what an `impl`
    // modifier already breaks.
    const exported = try parseProgramText(gpa,
        \\pub test "a thing holds" -> Result[(), IoError] { return .Ok(()) }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(exported.errors > 0);

    // A type declares no body, so there is nothing for the compiler to run.
    const typed = try parseProgramText(gpa,
        \\test struct Box { x: UInt8 }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(typed.errors > 0);

    // An `impl` declares no name and no body of its own either.
    const implemented = try parseProgramText(gpa,
        \\struct P { x: UInt8 }
        \\test impl P { pub fn get(p: P) -> UInt8 { copy(p.x) } }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expect(implemented.errors > 0);
}

test "an impl takes no modifier" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    // Both were parsed into slots the `impl` branch never reads, so a modifier
    // here said nothing and nothing said so. An `impl` declares no name for
    // `pub` to export and no type for `linear` to describe.
    const marked = try parseProgramText(gpa,
        \\struct P { x: UInt8 }
        \\pub impl P { pub fn get(p: P) -> UInt8 { copy(p.x) } }
        \\fn main() -> UInt8 { let p: P = .{ x = 1 }; P.get(p) }
    );
    try testing.expect(marked.errors > 0);

    const linear = try parseProgramText(gpa,
        \\struct P { x: UInt8 }
        \\linear impl P { pub fn get(p: P) -> UInt8 { copy(p.x) } }
        \\fn main() -> UInt8 { let p: P = .{ x = 1 }; P.get(p) }
    );
    try testing.expect(linear.errors > 0);

    // The members carry their own, and the type carries its own.
    const plain = try parseProgramText(gpa,
        \\@linear
        \\struct P { x: UInt8 }
        \\impl P { pub fn get(p: P) -> UInt8 { copy(p.x) } }
        \\fn main() -> UInt8 { let p: P = .{ x = 1 }; P.get(p) }
    );
    try testing.expectEqual(@as(u32, 0), plain.errors);
}

test "`match read` is a tag of its own" {
    // A flag beside `match_` would make every pass that cares re-derive the
    // difference, and the pass that cares most is the one that has not been
    // written yet.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\enum Colour { Red, Green }
        \\fn look(c: Colour) -> UInt8 { match read c { Red => 1, Green => 2 } }
        \\fn main() -> UInt8 { look(.Red) }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expect(std.mem.indexOf(u8, got.dump, "match_read") != null);
    try testing.expect(std.mem.indexOf(u8, got.dump, "match_ ") == null);
}

test "a refinement clause ends at a break inside a bound" {
    // The clause is the line its `where` opens, so the boundary between a
    // bound's `-` and its digits is a break like any other in it.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const codes = try codesOf(gpa,
        \\pub type Percent = Int8 where it in -
        \\    5..=99
        \\
        \\fn main() -> UInt8 { 42 }
        \\
    );
    try testing.expectEqualSlices(?Code, &.{ .s_separator, .s_entry }, codes);
}

test "the end of the file ends a refinement clause the way a break does" {
    // What the file ends with cannot change what it reports: a clause the
    // last line runs out of is refused whether or not a newline follows it.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const without = try codesOf(gpa, "pub type Percent = UInt8 where");
    const with = try codesOf(gpa, "pub type Percent = UInt8 where\n");
    try testing.expectEqualSlices(?Code, &.{.s_separator}, without);
    try testing.expectEqualSlices(?Code, without, with);
}

test "an interpolation records each value's format" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const got = try parseProgramText(arena.allocator(),
        \\fn show(x: UInt8) -> Str { "{x} {x:?}" }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, got.dump, "format display"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, got.dump, "format debug"));
}

test "an interpolation records the layout its format spec asks for" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const got = try parseProgramText(arena.allocator(),
        \\fn show(x: UInt8) -> Str { "{x:>4} {x:*^+6?}" }
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, got.dump, "format display >4"));
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, got.dump, "format debug *^+6?"));
}

test "an interpolation format spec is refused where it is empty or misspelled" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const codes = try codesOf(arena.allocator(),
        \\fn empty(x: UInt8) -> Str { "{x:}" }
        \\fn named(x: UInt8) -> Str { "{x:name}" }
        \\fn after() -> UInt8 { 0 }
    );
    try testing.expectEqualSlices(?Code, &.{ .s_format, .s_format }, codes);
}

test "a range pattern is read across a line break" {
    // A pattern is an expression and ends where one ends. The break a
    // refinement clause refuses is nothing to a range written in an arm, at
    // any of the boundaries a range has.
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    const got = try parseProgramText(gpa,
        \\fn classify(n: Int8) -> UInt8 {
        \\    match read n {
        \\        -
        \\        9..=-5 => 1,
        \\        0
        \\        ..=4 => 2,
        \\        5..=
        \\        9 => 3,
        \\        _ => 0,
        \\    }
        \\}
        \\
    );
    try testing.expectEqual(@as(u32, 0), got.errors);
    try testing.expectEqual(@as(usize, 3), std.mem.count(u8, got.dump, "range"));
}

test "a carrier mark attaches to a struct or an enum and is refused on a newtype" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const accepted = try parseProgramText(gpa,
        \\@carrier
        \\struct Session { user: Str }
        \\@(copyable, carrier)
        \\enum Visit { Page, Home }
    );
    try testing.expectEqual(@as(u32, 0), accepted.errors);
    const newtype = try parseProgramText(gpa,
        \\@carrier
        \\type Count = UInt8
    );
    try testing.expectEqual(@as(u32, 1), newtype.errors);
    const repeated = try parseProgramText(gpa,
        \\@(carrier, carrier)
        \\struct Session { user: Str }
    );
    try testing.expectEqual(@as(u32, 1), repeated.errors);
}

test "an unshareable mark attaches to any type declaration and is written once" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const accepted = try parseProgramText(gpa,
        \\@unshareable
        \\struct Cursor { at: UInt64 }
        \\@(opaque, unshareable)
        \\enum Mark { Start, End }
        \\@unshareable
        \\type Offset = UInt64
    );
    try testing.expectEqual(@as(u32, 0), accepted.errors);
    const repeated = try parseProgramText(gpa,
        \\@(unshareable, unshareable)
        \\struct Cursor { at: UInt64 }
    );
    try testing.expectEqual(@as(u32, 1), repeated.errors);
    const bare = try parseProgramText(gpa, "unshareable struct Cursor { at: UInt64 }\n");
    try testing.expectEqual(@as(u32, 1), bare.errors);
}

test "a shareable mark vouches only for a sealed newtype" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const accepted = try parseProgramText(gpa,
        \\@(opaque, linear, shareable)
        \\type Handle = UInt64
        \\@(opaque, shareable)
        \\type Name = UInt64
        \\@(opaque, copyable, shareable)
        \\type Descriptor = Int32
    );
    try testing.expectEqual(@as(u32, 0), accepted.errors);
    const refused = [_][]const u8{
        "@shareable\nstruct Pair { first: UInt64 }\n",
        "@(opaque, shareable)\nenum Mark { Start, End }\n",
        "@(linear, shareable)\ntype Unsealed = UInt64\n",
        "@(opaque, linear, shareable, unshareable)\ntype Both = UInt64\n",
        "@(opaque, shareable, shareable)\ntype Twice = UInt64\n",
        "shareable type Bare = UInt64\n",
    };
    for (refused) |text| {
        const got = try parseProgramText(gpa, text);
        try testing.expectEqual(@as(u32, 1), got.errors);
    }
}

test "every word that starts a declaration is consumed when written bare" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const words = [_][]const u8{
        "pub",     "internal", "export",    "opaque", "linear", "copyable", "carrier", "unshareable", "test",  "template", "derive",
        "impl",    "fn",       "import",    "use",    "enum",   "struct",   "let",     "type",        "alias", "trait",    "extern",
        "default", "@",        "shareable",
    };
    for (words) |word| {
        // Parsing returns only if recovery steps over the word.
        _ = try parseProgramText(gpa, word);
        const before_a_struct = try std.fmt.allocPrint(gpa, "{s} struct A {{ x: Str }}\n", .{word});
        _ = try parseProgramText(gpa, before_a_struct);
        const after_pub = try std.fmt.allocPrint(gpa, "pub {s} struct A {{ x: Str }}\n", .{word});
        _ = try parseProgramText(gpa, after_pub);
    }
    const bare = try parseProgramText(gpa, "carrier struct A { x: Str }\n");
    try testing.expectEqual(@as(u32, 1), bare.errors);
}

test "copyable declarations preserve policy and reject conflicting modifiers" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const accepted = try parseProgramText(gpa,
        \\@copyable
        \\struct Point { value: UInt8 }
        \\@copyable
        \\enum Switch { Off, On }
        \\@copyable
        \\type Counter = UInt64
    );
    try testing.expectEqual(@as(u32, 0), accepted.errors);
    try testing.expect(std.mem.indexOf(u8, accepted.dump, "decl copyable struct_") != null);
    const refused = try parseProgramText(gpa,
        \\@(linear, copyable)
        \\struct Point { value: UInt8 }
    );
    try testing.expect(refused.errors > 0);
    const shared = try parseProgramText(gpa,
        \\@(copyable, unshareable)
        \\struct Cursor { at: UInt64 }
    );
    try testing.expectEqual(@as(u32, 1), shared.errors);
}

test "a missing attribute comma preserves the remaining group and declaration" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const got = try parseProgramText(arena.allocator(),
        \\@(copyable derive(Equatable))
        \\struct Point { value: UInt8 }
    );
    try testing.expectEqual(@as(u32, 1), got.errors);
    try testing.expectEqual(@as(usize, 1), std.mem.count(u8, got.dump, "decl copyable struct_"));
}

test "attribute recovery preserves a following standalone derive's refusal" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const codes = try codesOf(arena.allocator(),
        \\@(copyable
        \\derive Mark for Point
        \\struct Point { value: UInt8 }
    );
    try testing.expect(std.mem.indexOfScalar(?Code, codes, .s_derive) != null);
}

test "attribute recovery reports each malformed prefix once" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const cases = [_]struct { text: []const u8, message: []const u8, keeps: []const u8 }{
        .{ .text = "pub linear struct P { x: UInt8 }", .message = "type policies are declaration attributes", .keeps = "decl pub struct_" },
        .{ .text = "pub @linear\nstruct P { x: UInt8 }", .message = "attributes precede the visibility", .keeps = "decl pub linear struct_" },
        .{ .text = "@derive struct P { x: UInt8 }", .message = "derive attributes carry a parenthesized trait list", .keeps = "struct_" },
        .{ .text = "@(derive)\nstruct P { x: UInt8 }", .message = "derive attributes carry a parenthesized trait list", .keeps = "struct_" },
        .{ .text = "@(linear\nstruct P { x: UInt8 }", .message = "expected `)`", .keeps = "decl linear struct_" },
        .{ .text = "@(foo bar)\nstruct P { x: UInt8 }", .message = "attribute names are closed", .keeps = "struct_" },
        .{ .text = "@\nfn main() -> UInt8 { 0 }", .message = "expected an attribute name after `@`", .keeps = "\"main\"" },
        .{ .text = "fn main() -> UInt8 { 0 }\n@", .message = "expected an attribute name after `@`", .keeps = "\"main\"" },
    };
    for (cases) |case| {
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "t.lin", .text = case.text };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        _ = try parse(gpa, &source, .from(0), tokens, &sink);
        if (sink.items().len != 1) {
            for (sink.items()) |item| std.debug.print("{s}: {s}\n", .{ case.text, item.message });
        }
        try testing.expectEqual(@as(usize, 1), sink.items().len);
        try testing.expectEqualStrings(case.message, sink.items()[0].message);
        const got = try parseProgramText(gpa, case.text);
        if (std.mem.indexOf(u8, got.dump, case.keeps) == null) std.debug.print("{s}\n{s}\n", .{ case.text, got.dump });
        try testing.expect(std.mem.indexOf(u8, got.dump, case.keeps) != null);
    }
}

test "attributes after the visibility keep their policy and derives" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\@derive(Debug) pub @linear @derive(Equatable)
        \\struct P { x: UInt8 }
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 1), sink.items().len);
    try testing.expectEqualStrings("attributes precede the visibility", sink.items()[0].message);
    const d = for (0..ast.declCount()) |i| {
        const id = node.DeclId.at(@intCast(i));
        if (ast.declTag(id) == .struct_) break id;
    } else return error.TestUnexpectedResult;
    try testing.expectEqual(node.OwnershipPolicy.linear, ast.declOwnershipPolicy(d));
    try testing.expectEqual(node.Visibility.pub_, ast.declVisibility(d));
    try testing.expectEqual(@as(usize, 2), ast.attachedDeriveTraitRange(d).len());
}

test "a test in an impl is written inside it and a member of nothing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\trait Marker {}
        \\struct P { x: UInt8 }
        \\impl P {
        \\    fn get() -> UInt8 { 0 }
        \\    test "holds" {}
        \\}
        \\impl Marker for P {
        \\    test "refused" {}
        \\}
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 1), sink.items().len);
    try testing.expectEqualStrings("a test does not sit in a trait implementation", sink.items()[0].message);
    var functions: usize = 0;
    for (0..ast.declCount()) |i| {
        const d = node.DeclId.at(@intCast(i));
        if (ast.declTag(d) != .function) continue;
        functions += 1;
        try testing.expectEqualStrings("P", ast.tokenText(ast.declOwner(d)));
        if (ast.declIsTest(d)) {
            try testing.expectEqual(TokenId.none, ast.memberOwner(d));
            try testing.expectEqual(TokenId.none, ast.declTrait(d));
        } else {
            try testing.expectEqualStrings("P", ast.tokenText(ast.memberOwner(d)));
        }
    }
    try testing.expectEqual(@as(usize, 3), functions);
}

test "a test in a trait is written inside it and a member of nothing" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\trait Sized {
        \\    fn size(self: Self) -> UInt8
        \\    fn twice(self: Self) -> UInt8 { self.size() * 2 }
        \\    test "doubles" {}
        \\    test trap "overflows" {}
        \\    let unit = 1
        \\    test "recovers" {}
        \\}
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 1), sink.items().len);
    try testing.expectEqual(Code.t_impl, sink.items()[0].code.?);
    try testing.expectEqualStrings("a trait holds signatures, projections, types and tests", sink.items()[0].message);
    var tests: usize = 0;
    var traps: usize = 0;
    var members: usize = 0;
    for (0..ast.declCount()) |i| {
        const d = node.DeclId.at(@intCast(i));
        if (ast.declTag(d) != .function) continue;
        try testing.expectEqualStrings("Sized", ast.tokenText(ast.declOwner(d)));
        if (ast.declIsTest(d)) {
            tests += 1;
            if (ast.declExpectsTrap(d)) traps += 1;
            try testing.expectEqual(TokenId.none, ast.memberOwner(d));
            try testing.expect(!ast.declIsSignature(d));
            try testing.expect(!ast.declIsProvided(d));
        } else {
            members += 1;
            try testing.expect(ast.declIsSignature(d));
        }
    }
    try testing.expectEqual(@as(usize, 3), tests);
    try testing.expectEqual(@as(usize, 1), traps);
    try testing.expectEqual(@as(usize, 2), members);
}

test "a dangling attribute reports its missing nominal declaration once" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\fn main() -> UInt8 { 0 }
        \\@copyable
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    _ = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 1), sink.items().len);
    try testing.expectEqualStrings("an attribute requires a nominal type declaration", sink.items()[0].message);
}

test "record shorthand keeps distinct expressions over one written name" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text = "fn make() -> Entry { .{ key, value = value } }" };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const value = ast.blockOf(ast.declBody(node.DeclId.at(0))).tail;
    const fields = ast.call(value).args;
    try testing.expectEqual(@as(usize, 4), fields.len);
    try testing.expect(fields[0] != fields[1]);
    try testing.expect(ast.fieldIsShorthand(fields[0], fields[1]));
    try testing.expectEqual(Expr.Tag.name_ref, ast.exprTag(fields[1]));
    try testing.expect(!ast.fieldIsShorthand(fields[2], fields[3]));
}

test "transparent observations preserve unary and postfix precedence" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text = "fn first() -> UInt8 { *view.field }\nfn second() -> UInt8 { (*view).field }\nfn third() -> UInt8 { **view }" };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const first = ast.blockOf(ast.declBody(node.DeclId.at(0))).tail;
    try testing.expectEqual(Expr.Tag.dereference, ast.exprTag(first));
    try testing.expectEqual(Expr.Tag.field, ast.exprTag(ast.unaryOperand(first)));
    const second = ast.blockOf(ast.declBody(node.DeclId.at(1))).tail;
    try testing.expectEqual(Expr.Tag.field, ast.exprTag(second));
    const group = ast.unaryOperand(second);
    try testing.expectEqual(Expr.Tag.grouped, ast.exprTag(group));
    try testing.expectEqual(Expr.Tag.dereference, ast.exprTag(ast.unaryOperand(group)));
    const third = ast.blockOf(ast.declBody(node.DeclId.at(2))).tail;
    try testing.expectEqual(Expr.Tag.dereference, ast.exprTag(third));
    try testing.expectEqual(Expr.Tag.dereference, ast.exprTag(ast.unaryOperand(third)));
    var steps = ast.placeSteps(second);
    try testing.expectEqual(second, steps.next().?);
    try testing.expectEqual(ast.unaryOperand(group), steps.next().?);
    try testing.expectEqual(@as(?ExprId, null), steps.next());
}

test "transparent observation contract paths settle projection order" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text = "fn inspect(view: borrow Holder) where carries(*view.item, (*view).item, **view) {}" };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const contracts = ast.declContracts(node.DeclId.at(0));
    try testing.expectEqual(@as(usize, 3), contracts.len);
    for (contracts) |contract| try testing.expectEqualStrings("view", ast.tokenText(contract.source.root));
    const first = ast.contractSteps(contracts[0].source);
    const second = ast.contractSteps(contracts[1].source);
    const third = ast.contractSteps(contracts[2].source);
    try testing.expectEqual(@as(usize, 2), first.len);
    try testing.expectEqual(@as(usize, 2), second.len);
    try testing.expectEqual(@as(usize, 2), third.len);
    try testing.expect(first[0] == .field and first[1] == .dereference);
    try testing.expect(second[0] == .dereference and second[1] == .field);
    try testing.expect(third[0] == .dereference and third[1] == .dereference);
}

test "transparent observation malformed contract paths recover" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try parseProgramText(arena.allocator(), "fn broken(view: borrow UInt8) where carries(*) {}\nfn next() -> UInt8 { 0 }");
    try testing.expect(parsed.errors > 0);
    try testing.expect(std.mem.indexOf(u8, parsed.dump, "next") != null);
}

test "read capture defaults preserve explicit conventions and array expressions" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text = "fn omitted() -> UInt8 { [item] || item }\n" ++
        "fn alias() -> UInt8 { [part = items[0]] || part }\n" ++
        "fn explicit() -> UInt8 { read [read item] || item }\n" ++
        "fn empty() -> UInt8 { [] || 0 }\n" ++
        "fn array() -> UInt8 { [item, other + 1] }" };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    for (0..4) |i| {
        const expr = ast.blockOf(ast.declBody(node.DeclId.at(@intCast(i)))).tail;
        try testing.expectEqual(Expr.Tag.lambda, ast.exprTag(expr));
        const lambda = ast.lambda(expr);
        try testing.expectEqual(node.Convention.read, lambda.invocation);
        try testing.expectEqual(i == 2, lambda.invocation_token != .none);
        if (i != 3) {
            try testing.expectEqual(@as(usize, 1), lambda.captures.len);
            try testing.expectEqual(node.Convention.read, lambda.captures[0].convention);
            try testing.expectEqual(i == 2, lambda.captures[0].convention_token != .none);
        }
    }
    const array = ast.blockOf(ast.declBody(node.DeclId.at(4))).tail;
    try testing.expectEqual(Expr.Tag.array_literal, ast.exprTag(array));
}

test "read capture alias initializers parse nested arrays and lambdas" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try parseProgramText(
        arena.allocator(),
        "fn nested() -> UInt8 { [part = [item][0], callback = [item] || item] || callback() + part }",
    );
    try testing.expectEqual(@as(u32, 0), parsed.errors);
    const bitwise = try parseProgramText(arena.allocator(), "fn bitwise() -> UInt8 { [item + 1] |value| value }");
    try testing.expectEqual(@as(u32, 0), bitwise.errors);
    try testing.expectEqual(@as(usize, 2), std.mem.count(u8, bitwise.dump, " bit_or tokens "));
    const malformed = try parseProgramText(arena.allocator(), "fn malformed() -> UInt8 { read [item + 1] |value| value }");
    try testing.expect(malformed.errors > 0);
}

test "read capture syntax preserves arrays of explicitly moded lambdas" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{
        "fn values() -> UInt8 { [read [] || 0, read [] || 1] }",
        "fn values() -> UInt8 { [sink [] || 0] }",
        "fn values() -> UInt8 { [|| 0, || 1] }",
    }) |source| {
        const parsed = try parseProgramText(arena.allocator(), source);
        try testing.expectEqual(@as(u32, 0), parsed.errors);
        try testing.expect(std.mem.indexOf(u8, parsed.dump, "array_literal") != null);
    }
}

test "callable invocation modes parse in generic bounds" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text = "fn apply[R: read fn() -> UInt8, M: inout fn() -> UInt8, S: sink fn() -> UInt8](r: R, inout m: M, sink s: S) -> UInt8 { r() + &m() + s() }" };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    try testing.expectEqual(@as(usize, 3), ast.callable_types.len);
    for (ast.callable_types, [_]node.Convention{ .read, .inout, .sink }) |callable, invocation| {
        try testing.expectEqual(invocation, callable.invocation);
        try testing.expect(callable.invocation_token != .none);
    }
}

test "a call's marker binds before arithmetic and argument conventions" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text = "fn arithmetic() -> UInt8 { &callback() + 1 }\n" ++
        "fn argument() -> UInt8 { assert_eq(&callback(), 1) }\n" ++
        "fn propagation() -> UInt8 { &callback()? }\n" ++
        "fn places() -> UInt8 { update(&(record.field), &items[0], &*view) }\n" ++
        "fn projection() -> UInt8 { &record.callback().field }\n" ++
        "fn indexed() -> UInt8 { &callbacks[0]() }\n" ++
        "fn receiver() -> UInt8 { &tally.counter.push(1).total() }" };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const arithmetic = ast.blockOf(ast.declBody(node.DeclId.at(0))).tail;
    try testing.expectEqual(Expr.Tag.add, ast.exprTag(arithmetic));
    try testing.expectEqual(Expr.Tag.call, ast.exprTag(ast.binary(arithmetic).lhs));
    try testing.expect(ast.callMarked(ast.binary(arithmetic).lhs));
    const argument = ast.blockOf(ast.declBody(node.DeclId.at(1))).tail;
    try testing.expectEqual(Expr.Tag.call, ast.exprTag(ast.call(argument).args[0]));
    try testing.expect(!ast.callMarked(argument));
    try testing.expect(ast.callMarked(ast.call(argument).args[0]));
    const propagation = ast.blockOf(ast.declBody(node.DeclId.at(2))).tail;
    try testing.expectEqual(Expr.Tag.try_, ast.exprTag(propagation));
    try testing.expectEqual(Expr.Tag.call, ast.exprTag(ast.unaryOperand(propagation)));
    try testing.expect(ast.callMarked(ast.unaryOperand(propagation)));
    const places = ast.blockOf(ast.declBody(node.DeclId.at(3))).tail;
    for (ast.call(places).args) |arg| try testing.expectEqual(Expr.Tag.marked, ast.exprTag(arg));
    const projection = ast.blockOf(ast.declBody(node.DeclId.at(4))).tail;
    try testing.expectEqual(Expr.Tag.field, ast.exprTag(projection));
    const projected_call = ast.unaryOperand(projection);
    try testing.expectEqual(Expr.Tag.call, ast.exprTag(projected_call));
    try testing.expect(ast.callMarked(projected_call));
    try testing.expectEqual(Expr.Tag.field, ast.exprTag(ast.call(projected_call).callee));
    const indexed = ast.blockOf(ast.declBody(node.DeclId.at(5))).tail;
    try testing.expect(ast.callMarked(indexed));
    try testing.expectEqual(Expr.Tag.index, ast.exprTag(ast.call(indexed).callee));
    // `&a.b.push(x).total()` marks the first call, whose callee selects
    // `push` from the place `a.b`; the call after it is unmarked.
    const outer = ast.blockOf(ast.declBody(node.DeclId.at(6))).tail;
    try testing.expect(!ast.callMarked(outer));
    const first = ast.unaryOperand(ast.call(outer).callee);
    try testing.expect(ast.callMarked(first));
    const push = ast.call(first).callee;
    try testing.expectEqualStrings("push", ast.tokenText(ast.exprMain(push)));
    try testing.expectEqual(Expr.Tag.field, ast.exprTag(ast.unaryOperand(push)));
}

test "lambda result annotations parse types and contracts after an arrow" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "contracts.lin", .text =
        \\fn main() -> UInt8 {
        \\    let inspect = [owner] |value: borrow UInt8| -> where carries(value), borrows(owner) value
        \\    let store = inout [sink held] |input: borrow UInt8| -> UInt8 where retains(held: input) { held = copy(input); 0 }
        \\    0
        \\}
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    var found: usize = 0;
    for (ast.exprs.items(.tag), 0..) |tag, i| {
        if (tag != .lambda) continue;
        const lambda = ast.lambda(ExprId.at(@intCast(i)));
        const contracts = ast.contracts[lambda.contracts.start..lambda.contracts.end];
        try testing.expect(lambda.result_arrow != .none);
        try testing.expectEqual(found != 0, lambda.result.wasWritten());
        try testing.expectEqual(@as(usize, if (found == 0) 2 else 1), contracts.len);
        if (found == 0) {
            try testing.expectEqual(.carries, contracts[0].kind);
            try testing.expectEqual(.borrows, contracts[1].kind);
            try testing.expectEqualStrings("owner", ast.tokenText(contracts[1].source.root));
        } else {
            try testing.expectEqual(.retains, contracts[0].kind);
            try testing.expectEqualStrings("held", ast.tokenText(contracts[0].destination.root));
        }
        found += 1;
    }
    try testing.expectEqual(@as(usize, 2), found);
    var prefix = try Ast.Builder.initPrefix(gpa, &ast);
    defer prefix.deinit();
    try testing.expectEqualDeep(ast.contracts, prefix.contracts.items);
    try testing.expectEqualDeep(ast.contract_steps, prefix.contract_steps.items);
    try testing.expectEqualSlices(ExprId, ast.extra, prefix.extra.items);
}

test "lambda result annotations reject old contracts and recover malformed results" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const cases = [_][]const u8{
        "fn main() -> UInt8 { let f = || -> where carries(*) {}; 0 }\nfn next() -> UInt8 { 0 }",
        "fn main() -> UInt8 { let f = || carries(value) {}; 0 }\nfn next() -> UInt8 { 0 }",
        "fn main() -> UInt8 { let f = || -> {}; 0 }\nfn next() -> UInt8 { 0 }",
        "fn main() -> UInt8 { let f = || -> UInt8, 7; 0 }\nfn next() -> UInt8 { 0 }",
        "fn main() -> UInt8 { let f = || -> fn() -> UInt8, || 7; 0 }\nfn next() -> UInt8 { 0 }",
        "fn main() -> UInt8 { let f = || -> where borrows(value); 0 }\nfn next() -> UInt8 { 0 }",
    };
    for (cases) |source| {
        const parsed = try parseProgramText(arena.allocator(), source);
        try testing.expect(parsed.errors > 0);
        try testing.expect(std.mem.indexOf(u8, parsed.dump, "next") != null);
    }
}

test "lambda result annotations preserve explicit and inferred result types" {
    const cases = [_]struct { source: []const u8, written: bool, arrow: bool }{
        .{ .source = "fn main() -> UInt8 { let f = || { 0 }; f() }", .written = false, .arrow = false },
        .{ .source = "fn main() -> UInt8 { let f = [number] || -> where borrows(number) { borrow number }; 0 }", .written = false, .arrow = true },
        .{ .source = "fn main() -> UInt8 { let f = [number] || -> borrow UInt8 where borrows(number) { borrow number }; 0 }", .written = true, .arrow = true },
        .{ .source = "fn main() -> UInt8 { let f = || -> [UInt8; 2] { [1, 2] }; 0 }", .written = true, .arrow = true },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "result.lin", .text = case.source };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        const ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expectEqual(@as(u32, 0), sink.error_count);
        var found: usize = 0;
        for (ast.exprs.items(.tag), 0..) |tag, i| {
            if (tag != .lambda) continue;
            const lambda = ast.lambda(ExprId.at(@intCast(i)));
            try testing.expectEqual(case.written, lambda.result.wasWritten());
            try testing.expectEqual(case.arrow, lambda.result_arrow != .none);
            found += 1;
        }
        try testing.expectEqual(@as(usize, 1), found);
    }
}

test "where contract lists share one separator with type predicates" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try parseProgramText(arena.allocator(),
        \\fn observe[T](value: T) -> borrow T where borrows(value), T: Copyable { borrow value }
        \\fn main() -> UInt8 { 0 }
    );
    try testing.expectEqual(@as(u32, 0), parsed.errors);
}

test "where contract lists attach to the nearest callable and reject bare clauses" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const cases = [_]struct { text: []const u8, valid: bool }{
        .{ .text = "fn make[T]() -> (fn(value: T) -> T where carries(value)) where T: Copyable {}", .valid = true },
        .{ .text = "fn make[T]() -> fn(value: T) -> T where T: Copyable {}", .valid = true },
        .{ .text = "fn make[T]() -> fn(value: T) -> T where carries(value) {}", .valid = true },
        .{ .text = "fn get(value: UInt8) -> UInt8 carries(value) { value }", .valid = false },
        .{ .text = "fn get(value: UInt8) -> UInt8 where carries(value) borrows(value) { value }", .valid = false },
        .{ .text = "fn get(cb: fn(value: UInt8) -> UInt8 carries(value)) {}", .valid = false },
    };
    for (cases) |case| {
        const parsed = try parseProgramText(arena.allocator(), case.text);
        try testing.expectEqual(case.valid, parsed.errors == 0);
    }
}

test "where contract lists keep nested callable contracts outside the function range" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "where.lin", .text =
        \\fn make[T](value: T) -> (fn(item: T) -> T where carries(item)) where carries(value), T: Copyable {}
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const function = node.DeclId.at(0);
    const outer = ast.declContracts(function);
    try testing.expectEqual(@as(usize, 1), outer.len);
    try testing.expectEqualStrings("value", ast.tokenText(outer[0].source.root));
    const callable = ast.callableType(ast.withoutTypeGroups(ast.declReturnRef(function)));
    const inner = ast.contracts[callable.contracts.start..callable.contracts.end];
    try testing.expectEqual(@as(usize, 1), inner.len);
    try testing.expectEqualStrings("item", ast.tokenText(inner[0].source.root));
    try testing.expectEqual(@as(usize, 1), ast.declWherePredicates(function).len);
}

test "where contract lists reject empty borrowing and retention sources" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const independent = try parseProgramText(arena.allocator(), "fn main() -> UInt8 { let callback = || -> where carries() 0; callback() }");
    try testing.expectEqual(@as(u32, 0), independent.errors);
    const cases = [_][]const u8{
        "fn main() -> UInt8 { let callback = || -> where borrows() 0; callback() }",
        "fn main() -> UInt8 { let callback = || -> where retains() 0; callback() }",
        "fn main() -> UInt8 { let callback = || -> where retains(value:) 0; callback() }",
        "fn main() -> UInt8 { let callback = || -> where carries(.Ok:) 0; callback() }",
    };
    for (cases) |source| {
        const parsed = try parseProgramText(arena.allocator(), source);
        try testing.expect(parsed.errors > 0);
    }
}

test "source contract trailing commas preserve enclosing boundaries" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const cases = [_][]const u8{
        "fn main() -> UInt8 { let callback = || -> where carries(), { 7 }; callback() }",
        "fn main() -> UInt8 { let callback = || -> UInt8 where carries(), 7; callback() }",
        "fn main() -> UInt8 { let callback = [owner] |value| -> where carries(value), borrows(owner), value; callback(7) }",
        "fn apply(callback: fn(value: UInt8) -> UInt8 where carries(value), other: UInt8) -> UInt8 { callback(other) }",
        "fn main() -> UInt8 { let callback: (fn() -> UInt8 where carries(),) = || 7; callback() }",
        "type Callback = fn() -> UInt8 where carries(),",
        "type Callback = fn() -> UInt8 where carries(),\nfn main() -> UInt8 { 0 }",
        "type Callback = fn() -> UInt8 where carries(),\ntype Other = UInt8",
        "type Pair = Wrapper[fn() -> UInt8 where carries(), fn() -> UInt8]",
        "fn main() -> UInt8 { let factory = || -> fn() -> UInt8 where carries(), || 7; factory()() }",
        "fn main() -> UInt8 { let factory = || -> fn() -> UInt8 where carries(), existing; factory()() }",
    };
    for (cases) |source| {
        const parsed = try parseProgramText(arena.allocator(), source);
        try testing.expectEqual(@as(u32, 0), parsed.errors);
    }
}

test "bare match arm jumps end at the arm comma" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const cases = [_][]const u8{
        "fn main() { loop { match item { None => break, Some(_) => continue, } } }",
        "fn main() { match item { None => return, Some(_) => {}, } }",
        "fn main() -> UInt8 { loop { match item { None => break 7, Some(_) => continue, } } }",
    };
    for (cases) |source| {
        const parsed = try parseProgramText(arena.allocator(), source);
        try testing.expectEqual(@as(u32, 0), parsed.errors);
    }
}

test "generated suffix relocation matches parsing after application source" {
    const gpa = testing.allocator;
    var diagnostic_arena = std.heap.ArenaAllocator.init(gpa);
    defer diagnostic_arena.deinit();
    var sink = Sink.init(diagnostic_arena.allocator());
    var interner: Interner = .empty;
    defer interner.deinit(gpa);
    var base = Modules.init(gpa, &sink, &interner);
    defer base.deinit();
    _ = try base.add(&.{.{ .file = @enumFromInt(0), .source = .{ .path = "library.lin", .text = "fn base(x: UInt8) -> UInt8 { x }" } }});
    var source = try base.finish();
    defer source.deinit(gpa);
    const generated: Source = .{
        .path = "generated.lin",
        .text = "@copyable\nstruct GeneratedBox[T] { value: T }\n" ++
            "fn boxed(x: UInt8) -> GeneratedBox[UInt8] { GeneratedBox[UInt8] { value = x } }\n" ++
            "fn generated(x: UInt8) -> UInt8 { let values = [x, 2]; let f = [x] |v: UInt8| -> UInt8 v + x; let g = inout [] |v: UInt8| v; let h = |v: UInt8| v; if x == 0 { f(values[0]) } else { 3 } }\n" ++
            "fn text(x: UInt8) -> Str { \"{x} {x:?}\" }\n" ++
            "fn range() -> UInt8 { let _r = 1..=3; 0 }\n" ++
            "impl Index[UInt64] for Board via scores\nimpl Board { trav positions via scores }\n" ++
            "fn selected[T](sink value: (Box[T]).Item.Next) { let _ = value }\n",
    };
    var cached = try Modules.initPrefix(gpa, &sink, &interner, &source);
    defer cached.deinit();
    _ = try cached.add(&.{.{ .file = @enumFromInt(1), .source = generated }});
    var expanded = try cached.finish();
    defer expanded.deinit(gpa);
    const saved_heads = try gpa.dupe(node.TypeRefId, expanded.struct_literal_heads);
    defer gpa.free(saved_heads);
    const saved_attribute_groups = try gpa.dupe(node.AttributeGroup, expanded.attribute_groups);
    defer gpa.free(saved_attribute_groups);
    var resumed = try Modules.initPrefix(gpa, &sink, &interner, &source);
    defer resumed.deinit();
    _ = try resumed.add(&.{.{ .file = @enumFromInt(1), .source = .{ .path = "application.lin", .text = "struct AppBox[T] { value: T }\nfn app(y: UInt8) -> UInt8 { let box = AppBox[UInt8] { value = y }; box.value }" } }});
    var before = resumed.view();
    var expected = try Modules.initPrefix(gpa, &sink, &interner, &before);
    defer expected.deinit();
    _ = try expected.add(&.{.{ .file = @enumFromInt(2), .source = generated }});
    const relocation = try resumed.appendGenerated(&source, &expanded);
    var actual = resumed.view();
    var want = expected.view();
    try testing.expect(!sink.hasErrors());
    try expectSourcePrefix(&want, &actual);
    try testing.expectEqualDeep(want.captures, actual.captures);
    try testing.expectEqualDeep(want.lambda_headers, actual.lambda_headers);
    try testing.expectEqualDeep(want.contracts, actual.contracts);
    try testing.expectEqualDeep(want.contract_steps, actual.contract_steps);
    try testing.expectEqualDeep(want.decl_attribute_groups, actual.decl_attribute_groups);
    try testing.expectEqualDeep(want.attribute_items, actual.attribute_items);
    try testing.expectEqualDeep(want.attribute_groups, actual.attribute_groups);
    try testing.expectEqualDeep(saved_heads, expanded.struct_literal_heads);
    try testing.expectEqualDeep(saved_attribute_groups, expanded.attribute_groups);
    const boundary: node.ParamRange = .{ .start = 0, .end = @intCast(source.params.len) };
    try testing.expectEqualDeep(boundary, relocation.value(boundary));
    try testing.expectEqual(ExprId.none, relocation.id(ExprId, .none));
}

test "named literal lookahead crosses nested type arguments once" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var source: std.ArrayList(u8) = .empty;
    try source.appendSlice(gpa, "fn main() -> UInt8 { let _value = ");
    for (0..400) |_| try source.appendSlice(gpa, "Cell[");
    try source.appendSlice(gpa, "UInt8");
    for (0..400) |_| try source.append(gpa, ']');
    try source.appendSlice(gpa, " { value = 1 }; 0 }");
    const parsed = try parseProgramText(gpa, source.items);
    try testing.expectEqual(@as(u32, 0), parsed.errors);
}

test "an index accepts a tuple key as one expression" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try parseProgramText(arena.allocator(), "fn main() -> UInt8 { let values = [1, 2]; (values)[0, 1] }");
    try testing.expectEqual(@as(u32, 0), parsed.errors);
    try testing.expect(std.mem.indexOf(u8, parsed.dump, "tuple_literal") != null);
}

test "field delegation parses implementation and traversal without bodies" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "delegation.lin", .text =
        \\impl[T] index.Index[UInt64] for Board[T] where T: Copyable via scores
        \\impl Board { trav positions via scores }
        \\fn via() -> UInt8 { 0 }
    };
    var sink = Sink.init(gpa);
    var names: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &names);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expect(!sink.hasErrors());
    try testing.expectEqual(@as(u32, 4), ast.declCount());
    var delegated: usize = 0;
    for (0..ast.declCount()) |i| {
        const d = node.DeclId.at(@intCast(i));
        if (ast.declVia(d) == .none) continue;
        delegated += 1;
        try testing.expectEqualStrings("scores", ast.tokenText(ast.declDelegation(d)));
        try testing.expectEqual(ExprId.none, ast.declInit(d));
        try testing.expectEqual(ExprId.none, ast.declBody(d));
    }
    try testing.expectEqual(@as(usize, 2), delegated);
}

test "field delegation missing target preserves later declarations" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "delegation.lin", .text =
        \\impl Index[UInt64] for Board via
        \\fn next() -> UInt8 { 0 }
        \\impl Board { trav positions via
        \\fn member() -> UInt8 { 0 }
        \\}
    };
    var sink = Sink.init(gpa);
    var names: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &names);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expect(sink.hasErrors());
    var functions: usize = 0;
    for (0..ast.declCount()) |i| {
        if (ast.declTag(.at(@intCast(i))) == .function) functions += 1;
    }
    try testing.expectEqual(@as(usize, 2), functions);
}

test "field delegation accepts contextual words as stored fields" {
    const cases = [_][]const u8{
        "impl Index[UInt64] for Board via type",
        "impl Index[UInt64] for Board via\nproj",
        "impl Board { trav positions via\ntrav }",
    };
    for (cases) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const source: Source = .{ .path = "delegation.lin", .text = text };
        var sink = Sink.init(gpa);
        var names: Interner = .empty;
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &names);
        var ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expect(!sink.hasErrors());
        for (0..ast.declCount()) |i| {
            const d = node.DeclId.at(@intCast(i));
            if (ast.declVia(d) != .none) try testing.expect(ast.declDelegation(d) != .none);
        }
    }
}

test "field delegation missing target preserves contextual declarations" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "delegation.lin", .text =
        \\impl Index[UInt64] for Board via
        \\type Alias = UInt8
        \\impl Board {
        \\    trav positions via
        \\    trav other = 0..4
        \\    trav more via
        \\    type Item = UInt8
        \\    trav last via
        \\    proj at(self: Self, i: UInt64) -> UInt8 { self.scores[i] }
        \\}
    };
    var sink = Sink.init(gpa);
    var names: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &names);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expect(sink.hasErrors());
    var preserved: usize = 0;
    var missing: usize = 0;
    for (0..ast.declCount()) |i| {
        const d = node.DeclId.at(@intCast(i));
        if (ast.declVia(d) != .none) {
            try testing.expectEqual(TokenId.none, ast.declDelegation(d));
            missing += 1;
        }
        const name = ast.declName(d);
        if (name == .none) continue;
        const text = ast.tokenText(name);
        for ([_][]const u8{ "Alias", "other", "Item", "at" }) |expected| {
            if (std.mem.eql(u8, text, expected)) preserved += 1;
        }
    }
    try testing.expectEqual(@as(usize, 4), missing);
    try testing.expectEqual(@as(usize, 4), preserved);
}

test "field delegation rejects added bodies receivers and field paths" {
    const cases = [_][]const u8{
        "impl Index[UInt64] for Board via scores {}\nfn next() -> UInt8 { 0 }",
        "impl Board { trav positions(self: Self) via scores }\nfn next() -> UInt8 { 0 }",
        "impl Board { trav positions via scores = 0..4 }\nfn next() -> UInt8 { 0 }",
        "impl Board { trav positions via scores {} }\nfn next() -> UInt8 { 0 }",
        "impl Index[UInt64] for Board via nested.scores\nfn next() -> UInt8 { 0 }",
    };
    for (cases) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const source: Source = .{ .path = "delegation.lin", .text = text };
        var sink = Sink.init(gpa);
        var names: Interner = .empty;
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &names);
        var ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expect(sink.hasErrors());
        var retained = false;
        for (0..ast.declCount()) |i| {
            const d = node.DeclId.at(@intCast(i));
            if (ast.declTag(d) == .function and std.mem.eql(u8, ast.tokenText(ast.declName(d)), "next")) retained = true;
        }
        try testing.expect(retained);
    }
}

test "field delegation accepts a trailing where comma before via" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "delegation.lin", .text =
        \\impl[T] Index[UInt64] for Board[T] where T: Copyable,
        \\via scores
    };
    var sink = Sink.init(gpa);
    var names: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &names);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expect(!sink.hasErrors());
    try testing.expectEqual(@as(u32, 1), ast.declCount());
    try testing.expectEqual(@as(usize, 1), ast.declWherePredicates(.at(0)).len);
    try testing.expectEqualStrings("scores", ast.tokenText(ast.declDelegation(.at(0))));
}

test "string literal postfix chains retain their literal and interpolation nodes" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\fn plain() -> UInt64 { "tea".to_owned_in(allocator).unwrap() }
        \\fn interpolated() -> UInt64 { "{value}".render(allocator).unwrap() }
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    var ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    for ([_]Expr.Tag{ .str_literal, .interp }, 0..) |literal, index| {
        const outer = ast.blockOf(ast.declBody(node.DeclId.at(@intCast(index)))).tail;
        try testing.expectEqual(Expr.Tag.call, ast.exprTag(outer));
        const unwrap = ast.call(outer).callee;
        try testing.expectEqual(Expr.Tag.field, ast.exprTag(unwrap));
        const inner = ast.unaryOperand(unwrap);
        try testing.expectEqual(Expr.Tag.call, ast.exprTag(inner));
        const method = ast.call(inner).callee;
        try testing.expectEqual(Expr.Tag.field, ast.exprTag(method));
        try testing.expectEqual(literal, ast.exprTag(ast.unaryOperand(method)));
    }
}

test "string literal postfix preserves numeric restrictions and newline boundaries" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    for ([_][]const u8{ "7?", "1.5?", "true?" }) |source| {
        const got = try parseWithDiagnostics(gpa, source);
        try testing.expect(got.errors > 0);
    }
    const separated = try parseProgramText(gpa,
        \\fn plain() -> Str {
        \\    "tea"
        \\    .Some("coffee")
        \\}
    );
    try testing.expectEqual(@as(u32, 0), separated.errors);
}

test "a computed length argument prints its expression" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try parseProgramText(arena.allocator(), "alias Four = Block[2 + 2]\n");
    try testing.expectEqual(@as(u32, 0), parsed.errors);
    try testing.expect(std.mem.indexOf(u8, parsed.dump, "Block[2 + 2]") != null);
}

test "inferred array lengths remain syntax rather than name expressions" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try parseProgramText(arena.allocator(),
        \\fn main() -> UInt8 { let values: [[UInt8; _]; _] = [[1, 2]]; values[0][0] }
    );
    try testing.expectEqual(@as(u32, 0), parsed.errors);
    try testing.expect(std.mem.indexOf(u8, parsed.dump, "[[UInt8; _]; _]") != null);
    try testing.expect(std.mem.indexOf(u8, parsed.dump, "name_ref \"_\"") == null);
}

test "benchmark declarations preserve contextual bench names" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\import std.bench
        \\bench "sum" { bench.iter(work) }
        \\test "ordinary" {}
        \\fn work() { bench.black_box(1) }
        \\struct P {}
        \\impl P { bench "member" -> Result[bench.Measurement, Failure] { bench.iter(work) } }
        \\trait Marker { bench "trait" { bench.iter(work) } }
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 0), sink.items().len);
    var benchmarks: usize = 0;
    var tests: usize = 0;
    for (0..ast.declCount()) |i| {
        const d = node.DeclId.at(@intCast(i));
        if (ast.declIsBenchmark(d)) {
            benchmarks += 1;
            try testing.expect(ast.declIsCase(d));
            try testing.expect(!ast.declIsTest(d));
            try testing.expectEqual(node.Decl.Tag.function, ast.declTag(d));
            try testing.expectEqual(TokenId.none, ast.memberOwner(d));
            try testing.expectEqual(TokenId.none, ast.declTrait(d));
        } else if (ast.declIsTest(d)) tests += 1;
    }
    try testing.expectEqual(@as(usize, 3), benchmarks);
    try testing.expectEqual(@as(usize, 1), tests);
}

test "benchmark declarations refuse invalid case shapes" {
    const cases = [_]struct { text: []const u8, message: []const u8 }{
        .{ .text = "bench \"\" {}", .message = "a benchmark's name is not empty" },
        .{ .text = "bench \" space\" {}", .message = "a benchmark's name has no space at either end" },
        .{ .text = "bench \"generic\"[T] {}", .message = "a benchmark is not generic" },
        .{ .text = "bench \"parameters\"(x: UInt8) {}", .message = "a benchmark takes no parameters" },
        .{ .text = "pub bench \"visible\" {}", .message = "a benchmark declares no visibility" },
        .{ .text = "export bench \"exported\" {}", .message = "a benchmark declares no export" },
        .{ .text = "impl Marker for Value { bench \"member\" {} }", .message = "a benchmark does not sit in a trait implementation" },
        .{ .text = "bench trap \"trap\" {}", .message = "a program is a list of declarations" },
        .{ .text = "bench fn old() {}", .message = "a program is a list of declarations" },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const source: Source = .{ .path = "t.lin", .text = case.text };
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        _ = try parse(gpa, &source, .from(0), tokens, &sink);
        var found = false;
        for (sink.items()) |diagnostic| {
            if (std.mem.eql(u8, diagnostic.message, case.message)) found = true;
        }
        try testing.expect(found);
    }
}

test "soa qualified array parses at each fixed-array type use" {
    const cases = [_][]const u8{
        "fn advance(inout values: @soa [Particle; 2]) {}",
        "fn arrange() -> @soa [Particle; 2] { [] }",
        "fn prepare() { let values: @soa [Particle; 2] = [] }",
        "struct Holder { particles: @soa [Particle; 2] }",
        "struct Holder { particles: @simd @soa [Particle; 2] }",
        "fn advance(inout values: @soa @simd [Particle; 2]) {}",
    };
    for (cases) |source| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const codes = try codesOf(arena.allocator(), source);
        try testing.expectEqual(@as(usize, 0), codes.len);
    }
}

test "collection type qualifiers attach to the resolved member syntax" {
    const cases = [_]struct { written: []const u8, kind: node.TypeRef.Kind, name: []const u8, soa: bool, simd: bool }{
        .{ .written = "@soa Vec[Particle]", .kind = .named, .name = "Vec", .soa = true, .simd = false },
        .{ .written = "@soa mem.Slice[Particle]", .kind = .selection, .name = "Slice", .soa = true, .simd = false },
        .{ .written = "@simd mem.Vec[Particle]", .kind = .selection, .name = "Vec", .soa = false, .simd = true },
        .{ .written = "@simd @soa mem.View[Particle]", .kind = .selection, .name = "View", .soa = true, .simd = true },
        .{ .written = "@soa @simd mem.View[Particle]", .kind = .selection, .name = "View", .soa = true, .simd = true },
    };
    for (cases) |case| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const gpa = arena.allocator();
        const source: Source = .{ .path = "t.lin", .text = try std.fmt.allocPrint(gpa, "fn take(values: {s}) {{}}", .{case.written}) };
        var sink = Sink.init(gpa);
        var interner: Interner = .empty;
        const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
        var ast = try parse(gpa, &source, .from(0), tokens, &sink);
        try testing.expect(!sink.hasErrors());
        const written = ast.params[0].written;
        try testing.expectEqual(case.kind, written.kind);
        try testing.expectEqualStrings(case.name, ast.tokenText(written.name));
        try testing.expectEqual(case.soa, written.soa);
        try testing.expectEqual(case.simd, written.simd);
        const span = ast.writtenSpan(written);
        try testing.expectEqualStrings(case.written, source.text[span.start..span.end]);
        if (case.kind == .selection) {
            const namespace = ast.selectionBase(written);
            try testing.expect(!namespace.soa and !namespace.simd);
            try testing.expectEqualStrings("mem", ast.tokenText(namespace.name));
        }
    }
}

test "soa qualified array diagnoses nonarrays and repeated qualifiers" {
    const cases = [_][]const u8{
        "fn advance(inout values: @soa Particle) {}",
        "fn advance(inout values: @simd @soa @simd [Particle; 2]) {}",
        "fn advance(inout values: @soa @soa [Particle; 2]) {}",
        "fn advance(inout values: @soa @soa mem.Vec[Particle]) {}",
    };
    for (cases) |source| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const codes = try codesOf(arena.allocator(), source);
        try testing.expectEqualSlices(?Code, &.{.s_type}, codes);
    }
}

test "simd qualified array type syntax accepts numeric and Bool lanes" {
    const cases = [_][]const u8{
        "fn consume(value: @simd [Float32; 4]) {}",
        "fn consume(value: @simd [Bool; 9]) {}",
        "fn consume[let n: UInt64](value: @simd [Float32; n]) {}",
    };
    for (cases) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const codes = try codesOf(arena.allocator(), text);
        try testing.expectEqual(@as(usize, 0), codes.len);
    }
}

test "simd qualified array refuses a nonarray as a type error" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const codes = try codesOf(arena.allocator(), "fn consume(value: @simd Float32) {}");
    try testing.expect(std.mem.indexOfScalar(?Code, codes, .s_nesting) == null);
    try testing.expect(std.mem.indexOfScalar(?Code, codes, .s_type) != null);
}

test "simd qualified array syntax reaches every written type position" {
    const cases = [_][]const u8{
        "fn produce() -> @simd [Float32; 4] { [1.0, 2.0, 3.0, 4.0] }",
        "fn produce(values: borrow @simd [Float32; 4]) -> borrow @simd [Float32; 4] where borrows(values) { values }",
        "fn local() { let values: @simd [Float32; 4] = [1.0, 2.0, 3.0, 4.0] }",
        "fn take(callback: fn() -> @simd [Float32; 4]) {}",
        "fn local() { let f = [] || -> @simd [Float32; 4] { [1.0, 2.0, 3.0, 4.0] } }",
        "enum Packet { Data(@simd [Float32; 4]) }",
        "struct Holder { values: @simd [Float32; 4] }",
    };
    for (cases) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const codes = try codesOf(arena.allocator(), text);
        if (codes.len != 0) std.debug.print("\nqualified type position: {s}\ncodes: {any}\n", .{ text, codes });
        try testing.expectEqual(@as(usize, 0), codes.len);
    }
}

test "simd generic arguments use the ordinary written type reader" {
    const cases = [_][]const u8{
        "fn consume(values: mem.Vec[@simd [Float32; 3]]) {}",
        "fn local() { let values = make[@simd [Float32; 3]]() }",
        "type Wrapped = Wrapper[@simd [Float32; 3]]",
        "fn consume(values: Wrapper[borrow @simd [Bool; 9]]) {}",
    };
    for (cases) |text| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const codes = try codesOf(arena.allocator(), text);
        if (codes.len != 0) std.debug.print("\ngeneric type argument: {s}\ncodes: {any}\n", .{ text, codes });
        try testing.expectEqual(@as(usize, 0), codes.len);
    }
}

test "function requires clauses parse ordinary ordered predicates" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const parsed = try parseProgramText(arena.allocator(),
        \\fn bounded[let lanes: UInt64](active: UInt64) -> UInt64
        \\where requires(active <= lanes), requires(active == 0 || active + 1 > active) { active }
        \\fn main() -> UInt8 { bounded[3](2) }
    );
    try testing.expectEqual(@as(u32, 0), parsed.errors);
}

test "function requires clauses own ordered syntax and survive prefix copying" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const source: Source = .{ .path = "requires.lin", .text = "fn bounded(active: UInt64, lanes: UInt64) -> UInt64 where requires(active <= lanes), requires(active == 0 || active + 1 > active) { active }" };
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(u32, 0), sink.error_count);
    const clauses = ast.declPreconditions(.at(0));
    try testing.expectEqual(@as(usize, 2), clauses.len);
    try testing.expectEqualStrings("requires", ast.tokenText(clauses[0].at));
    try testing.expectEqual(Tag.r_paren, ast.tokenTag(clauses[0].close));
    try testing.expectEqual(node.Expr.Tag.le, ast.exprTag(clauses[0].condition));
    try testing.expectEqual(node.Expr.Tag.logical_or, ast.exprTag(clauses[1].condition));
    const Attempt = struct {
        fn run(allocator: std.mem.Allocator, diagnostics: *Sink, names: *Interner, original: *const Ast) !void {
            var module = try Modules.initPrefix(allocator, diagnostics, names, original);
            defer module.deinit();
            var copy = try module.finish();
            defer copy.deinit(allocator);
            try testing.expectEqualDeep(original.preconditions, copy.preconditions);
            try testing.expect(original.preconditions.ptr != copy.preconditions.ptr);
            try testing.expectEqual(@as(usize, 2), copy.declPreconditions(.at(0)).len);
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, Attempt.run, .{ &sink, &interner, &ast });
    const moved: @import("../syntax/relocation.zig").Relocation = .{ .source = .{ .tokens = 10, .exprs = 2, .preconditions = 1 }, .destination = .{ .tokens = 20, .exprs = 7, .preconditions = 5 } };
    const row = moved.value(node.Precondition{ .at = .at(10), .condition = .at(2), .close = .at(14) });
    try testing.expectEqual(TokenId.at(20), row.at);
    try testing.expectEqual(ExprId.at(7), row.condition);
    try testing.expectEqual(TokenId.at(24), row.close);
    const range = moved.value(node.PreconditionRange{ .start = 1, .end = 3 });
    try testing.expectEqual(node.PreconditionRange{ .start = 5, .end = 7 }, range);
}

test "function requires clauses recover empty and unclosed predicates" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    for ([_][]const u8{
        "fn bad() where requires() {}\nfn following() {}",
        "fn bad(n: UInt64) where requires(n < 3 {}\nfn following() {}",
    }) |source| {
        const parsed = try parseProgramText(arena.allocator(), source);
        try testing.expect(parsed.errors != 0);
        try testing.expect(std.mem.indexOf(u8, parsed.dump, "following") != null);
    }
}

test "requires stays on declarations rather than lambda and callable type headers" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    const controls = [_][]const u8{
        "fn requires(active: Bool) -> Bool { active }\nfn main() -> UInt8 { if requires(true) { 0 } else { 1 } }",
        "fn take(callback: fn(value: Bool) -> Bool) { let _answer = callback(true) }",
        "fn main() { let callback = |active: Bool| -> Bool { active }; let _answer = callback(true) }",
        "fn target(active: Bool) -> Bool { active }\nfn make(flag: Bool) -> fn(active: Bool) -> Bool where requires(flag) { target }",
    };
    for (controls) |source| try testing.expectEqual(@as(u32, 0), (try parseProgramText(gpa, source)).errors);
    const refused = [_][]const u8{
        "fn take(active: Bool, callback: fn(value: Bool) -> Bool where requires(active)) {}",
        "fn main() { let callback = |active: Bool| -> Bool where requires(active) { active }; let _answer = callback(true) }",
    };
    for (refused) |source| try testing.expect((try parseProgramText(gpa, source)).errors != 0);
}

test "enum member annotations retain display formats and explicit conversion arguments" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\@derive(Display)
        \\enum Failure {
        \\    Allocation(@from mem.Oom),
        \\    @display("Invalid input {0}")
        \\    Invalid(UInt64),
        \\}
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 0), sink.items().len);
    const d = for (0..ast.declCount()) |i| {
        const id = node.DeclId.at(@intCast(i));
        if (ast.declTag(id) == .enum_) break id;
    } else return error.TestUnexpectedResult;
    const variants = ast.declVariants(d);
    try testing.expectEqual(@as(usize, 2), variants.len);
    const field = ast.variantFields(variants[0])[0];
    try testing.expectEqualStrings("from", ast.tokenText(field.payload_marker));
    const annotation = ast.siteAnnotations(variants[1].annotations)[0];
    try testing.expectEqualStrings("display", ast.tokenText(annotation.namespace));
    try testing.expect(ast.annotationArguments(annotation)[0].value != .none);
    const traits = ast.attachedDeriveTraits(d);
    try testing.expectEqual(@as(usize, 2), traits.len);
    try testing.expect(!traits[0].payload_marker);
    try testing.expect(traits[1].payload_marker);
    try testing.expectEqualDeep(field.written, ast.typeArgs(traits[1].ref.args)[0]);
}

test "site annotations retain typed field defaults and named or positional metadata" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();
    var sink = Sink.init(gpa);
    var interner: Interner = .empty;
    const source: Source = .{ .path = "t.lin", .text =
        \\@derive(cli.Arguments)
        \\@cli.about("Train XOR")
        \\struct Options {
        \\    @cli.option("--steps", short: "-n", min: 1)
        \\    steps: UInt64 = 150,
        \\    @cli.option(long = "--device", aliases = [("--cpu", .Cpu), ("--gpu", .Gpu)])
        \\    device: Device = .Cpu,
        \\    @cli.positional
        \\    inputs: Option[(Bit, Bit)],
        \\}
    };
    const tokens = try tokenize(gpa, &source, .from(0), &sink, &interner);
    const ast = try parse(gpa, &source, .from(0), tokens, &sink);
    try testing.expectEqual(@as(usize, 0), sink.items().len);
    const d = for (0..ast.declCount()) |i| {
        const id = node.DeclId.at(@intCast(i));
        if (ast.declTag(id) == .struct_) break id;
    } else return error.TestUnexpectedResult;
    const attributes = ast.siteAnnotations(ast.declAnnotationRange(d));
    try testing.expectEqual(@as(usize, 1), attributes.len);
    try testing.expectEqualStrings("cli", ast.tokenText(attributes[0].namespace));
    try testing.expectEqualStrings("about", ast.tokenText(attributes[0].name));
    const fields = ast.declFields(d);
    try testing.expectEqual(@as(usize, 3), fields.len);
    const option = ast.siteAnnotations(fields[0].annotations)[0];
    try testing.expectEqualStrings("option", ast.tokenText(option.name));
    const args = ast.annotationArguments(option);
    try testing.expectEqual(@as(usize, 3), args.len);
    try testing.expectEqual(TokenId.none, args[0].name);
    try testing.expectEqualStrings("short", ast.tokenText(args[1].name));
    try testing.expectEqualStrings("min", ast.tokenText(args[2].name));
    try testing.expectEqual(node.Expr.Tag.int_literal, ast.exprTag(fields[0].default_value));
    const named = ast.siteAnnotations(fields[1].annotations)[0];
    try testing.expectEqualStrings("option", ast.tokenText(named.name));
    try testing.expectEqualStrings("long", ast.tokenText(ast.annotationArguments(named)[0].name));
    try testing.expectEqualStrings("aliases", ast.tokenText(ast.annotationArguments(named)[1].name));
    try testing.expectEqualStrings("positional", ast.tokenText(ast.siteAnnotations(fields[2].annotations)[0].name));
    try testing.expectEqual(ExprId.none, fields[2].default_value);

    var prefix = try Modules.initPrefix(gpa, &sink, &interner, &ast);
    defer prefix.deinit();
    const cloned = prefix.view();
    try expectSourcePrefix(&ast, &cloned);
}
