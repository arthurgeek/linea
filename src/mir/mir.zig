const std = @import("std");
const testing = std.testing;

const Span = @import("../support/span.zig").Span;
const Loc = @import("../support/span.zig").Loc;
const FileId = @import("../support/source.zig").FileId;
const Table = @import("../support/table.zig").Table;
const types_mod = @import("../sema/types.zig");
const TypeId = types_mod.TypeId;
const Layout = types_mod.Layout;
const node = @import("../syntax/node.zig");

pub const BlockId = enum(u32) {
    _,

    pub fn at(i: u32) BlockId {
        return @enumFromInt(i);
    }

    pub fn index(self: BlockId) u32 {
        return @intFromEnum(self);
    }
};

pub const InstId = enum(u32) {
    none = std.math.maxInt(u32),
    _,

    pub fn at(i: u32) InstId {
        return @enumFromInt(i);
    }

    pub fn index(self: InstId) u32 {
        return @intFromEnum(self);
    }
};

/// Which function, within the module. A call names one of these rather than a
/// symbol, so the backend needs nothing from the frontend to emit it.
pub const FunctionId = enum(u32) {
    /// No function. What a module with no entry point names as its entry: a
    /// library has none to name, and a dump of a root that declared none has
    /// nothing to point at either.
    none = std.math.maxInt(u32),
    _,

    pub fn at(i: u32) FunctionId {
        return @enumFromInt(i);
    }

    pub fn index(self: FunctionId) u32 {
        return @intFromEnum(self);
    }
};

/// A slot of storage. Every binding has one, and lowering allocates more of
/// its own -- a conditional needs a slot to carry a value between its arms --
/// so a binding's handle is not its slot's and the two are related by a table.
pub const LocalId = enum(u32) {
    _,

    pub fn at(i: u32) LocalId {
        return @enumFromInt(i);
    }

    pub fn index(self: LocalId) u32 {
        return @intFromEnum(self);
    }
};

/// What a trap reports. The backend passes this to the runtime, which turns it
/// into a message, so the two agree on a small integer rather than a string.
pub const TrapKind = enum(u8) {
    overflow,
    division_by_zero,
    conversion_out_of_range,
    /// Reserved. Numbering is part of the runtime interface, so a kind is
    /// added at the end and never renumbered; taking these now keeps a later
    /// addition from moving one that generated code already refers to.
    unreachable_reached,
    assertion_failed,
    panic,
    /// An index no element sits at. Appended, because the numbering is a
    /// runtime interface and a kind inserted anywhere else silently renumbers
    /// code already emitted.
    index_out_of_bounds,
    /// An offset that is not a multiple of the access's width. A different
    /// failure from an index out of bounds -- the value fits, and where it
    /// would sit is what is wrong -- so it carries its own message. Appended,
    /// for the reason above.
    misaligned_access,
    /// A NaN where an integer was asked for. Distinct from a value out of
    /// range, because a NaN is not a value the target failed to hold -- it is
    /// not a number at all, and a message about a range would describe
    /// something that never applied. Appended, because the numbering is a
    /// runtime interface.
    not_a_number,
    /// A declaration-local required predicate was false at function entry.
    precondition_failed,

    pub fn describe(self: TrapKind) []const u8 {
        return switch (self) {
            .overflow => "integer overflow",
            .division_by_zero => "division by zero",
            .conversion_out_of_range => "value out of range for its type",
            .unreachable_reached => "reached unreachable code",
            .assertion_failed => "assertion failed",
            .panic => "panic",
            .index_out_of_bounds => "index out of bounds",
            .misaligned_access => "misaligned access",
            .not_a_number => "not a number",
            .precondition_failed => "precondition failed",
        };
    }
};

pub const Inst = struct {
    tag: Tag,
    result_role: ResultRole = .value,
    /// Storage reached by an array value or managed address.
    array_storage: types_mod.ArrayStorage = .ordinary,
    /// The type this instruction produces. Terminators produce nothing and
    /// carry `.unit`.
    ty: TypeId,
    /// Where it came from, so a trap can name a source location.
    span: Span,
    data: Data,

    /// Provenance for aggregate transfers that lowering introduces or expands.
    pub const TransferReason = enum(u8) {
        unspecified,
        explicit_copy,
        swizzle_snapshot,
        assignment_snapshot,
    };

    pub const Tag = enum(u8) {
        // Values.
        constant,
        /// The address of a blob of bytes the module carries. `bytes` indexes
        /// the module's pool, which is keyed by the bytes themselves, so two
        /// literals spelling the same text name one blob.
        bytes_addr,
        /// One part of the source position of this instruction's span, in the
        /// effective source file from `instructionLocation`: the address or length of the
        /// file's path, or the line or column. Kept as a span until the
        /// backend, which is the pass that holds the source text and the path
        /// a trap names, so a location built here and a trap's own agree.
        source_site,
        /// The address of read-only data the module carries. `static` indexes
        /// the module's `statics`, and `ty` is that entry's type. A constant a
        /// program borrows is read from here, so nothing may write through it.
        static_addr,
        /// Exposes a managed storage address for a checked span descriptor.
        address_bits,
        /// An opaque host use of live storage. It retains no address and
        /// transfers no ownership. The address is the sole operand.
        benchmark_barrier,

        // Memory.
        load,
        store,
        /// The managed address of a slot. Its result role keeps it distinct
        /// from an integer value, and its `ty` is what it points at.
        addr_of,
        /// Forms a readonly pointer value from checked managed storage.
        borrow,
        /// Projects the referent storage of a readonly pointer value.
        observe,
        /// A load through an address rather than from a named slot. The
        /// operand is the address.
        load_indirect,
        /// A store through an address. `lhs` is the address and `rhs` the
        /// value, so this reuses the binary payload rather than minting one.
        store_indirect,
        /// A load through a raw integer handle after lowering emitted the
        /// buffer operation's bounds and alignment checks.
        load_raw,
        /// A store through a raw integer handle after lowering emitted the
        /// buffer operation's bounds and alignment checks.
        store_raw,
        /// A checked heap address pointing at a concrete typed element.
        storage_addr,
        /// Initializes the range at `lhs` from the live rows of the owned
        /// columnar vector at `rhs`, preserving its backing and capacity.
        columnar_vec_range,
        /// Narrows an existing columnar range into an Option destination.
        columnar_subspan,
        /// Forms two exclusive views partitioning the live rows at one index.
        columnar_split,
        /// Initializes an ordinary Slice backed by one column's live rows.
        columnar_slice,
        /// Initializes a scoped ordinary View of one column.
        columnar_view,
        /// Copies one indexed field or an explicitly copied whole row.
        columnar_read,
        /// Replaces one field or row of an owned columnar collection.
        columnar_write,
        /// Names the original field with its collection's access authority.
        columnar_field_addr,
        /// The address of a field within a value held in memory: the value's
        /// address, an offset into it, which part of the value's type the
        /// address selects (`Part`), and, for a variant's payload, which
        /// variant (`Variant`). Read as a binary operation over the first
        /// two, `lhs` and `rhs`, through `binaryOf`.
        ///
        /// The part is what tells two fields apart where the offset cannot:
        /// zero-sized fields share their offset with what follows them, and
        /// a field owing its settlement is held to one take by its identity.
        ///
        /// Not an `add`. An offset within a value cannot leave it, so there is
        /// nothing to check, and routing it through the checked add would emit
        /// a test that can never fail.
        field_addr,
        /// Copies a value held in memory. `lhs` is the destination address and
        /// `rhs` the source; `ty` says how much to copy.
        ///
        /// Binding such a value is a copy rather than a move of a word. Two
        /// names sharing one buffer would make a later write through either
        /// visible through both, which no rule of the language allows.
        ///
        /// The source stays a live value afterwards: this is what an explicit
        /// `copy(e)` becomes, and nothing else. Every other transfer of an
        /// aggregate is a `move_value`.
        copy_value,
        /// Moves a value held in memory: the same blit as `copy_value`, with
        /// the same payload, after which the source holds nothing the program
        /// may read. The two are one instruction to the backend and two to a
        /// reader asking whether the source is still owned.
        move_value,

        // Arithmetic.

        bit_and,
        bit_xor,
        bit_or,
        shift_left,
        shift_right,
        add,
        sub,
        mul,
        div,
        /// What a truncating division leaves. Its sign follows the dividend,
        /// and it carries the same two failures division does: a zero divisor,
        /// and the one signed pair whose quotient has no representation.
        rem,
        neg,

        // Comparison. Yields a boolean, so nothing checks its range.
        cmp_eq,
        cmp_ne,
        cmp_lt,
        cmp_le,
        cmp_gt,
        cmp_ge,

        // Conversion between the two register classes. These exist because a
        // float and an integer are different encodings of a number, where the
        // integer conversions are one value re-tested -- so those are a
        // `check` and these are instructions.

        /// An integer becomes the nearest value of the float type `ty`
        /// names. Defined for every input and may round; the operand's own
        /// type says whether its word is read signed.
        int_to_float,
        /// A float becomes the integer `ty` names, truncating toward
        /// zero. The backend guards it: a NaN and a value whose truncation
        /// the target cannot hold trap rather than convert, because there is
        /// no integer the result could honestly be.
        float_to_int,
        /// A `Float32` becomes the `Float64` of the same value. Exact.
        float_extend,
        /// A `Float64` becomes the nearest `Float32`, rounding to nearest with
        /// ties to even; a finite value beyond binary32's range becomes the
        /// infinity of its sign, and NaN stays NaN.
        float_truncate,
        /// A float's IEEE 754 bits as the unsigned integer of the same width,
        /// or such an integer's bits as the float. Every bit is kept, a NaN's
        /// sign and payload included.
        bit_cast,
        /// A checked runtime math operation over one or two Float64 values.
        float_math,

        // Verification.

        /// Verifies its operand and traps with the given kind if it fails.
        /// What is verified follows from the kind: a range test against `ty`,
        /// or a non-zero test for a divisor.
        ///
        /// This stays one instruction rather than a comparison and a branch
        /// because how a range test is written depends on the widest machine
        /// integer available, and a machine-independent representation cannot
        /// state that. The backend expands it.
        check,
        /// A call. Control returns to the instruction after it, so this is not
        /// a terminator and does not end its block.
        call,
        /// The code address of one concrete function.
        function_addr,
        /// The code address of a C-callable entry to one concrete function,
        /// passed to an `extern` that calls it back. The entry takes the
        /// function's parameters in their C widths and calls the body.
        foreign_function_addr,
        /// A call through one structural callable value.
        call_indirect,

        // Control flow. Every block ends in exactly one of these.
        /// A direct call that cannot return control to this block.
        call_noreturn,
        /// An indirect call that cannot return control to this block.
        call_indirect_noreturn,
        ret,
        jump,
        branch,
        trap,

        pub fn isBitwise(self: Tag) bool {
            return switch (self) {
                .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right => true,
                else => false,
            };
        }

        pub fn isTerminator(self: Tag) bool {
            return switch (self) {
                .call_noreturn, .call_indirect_noreturn, .ret, .jump, .branch, .trap => true,
                else => false,
            };
        }

        pub fn payload(self: Tag) Payload {
            return switch (self) {
                .constant => .constant,
                .bytes_addr => .bytes,
                .source_site => .site,
                .static_addr => .static,
                .load, .addr_of => .local,
                .load_indirect, .borrow, .observe, .address_bits, .benchmark_barrier => .unary,
                .load_raw, .store_raw, .storage_addr => .raw_access,
                .store_indirect, .copy_value, .move_value, .columnar_vec_range => .binary,
                .columnar_subspan => .subspan,
                .columnar_split => .columnar_split,
                .columnar_slice, .columnar_view => .column_projection,
                .columnar_read, .columnar_write, .columnar_field_addr => .column_transfer,
                .field_addr => .field,
                .store => .store,
                .bit_and, .bit_xor, .bit_or, .shift_left, .shift_right, .add, .sub, .mul, .div, .rem => .binary,
                .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => .binary,
                .neg, .ret, .int_to_float, .float_to_int, .float_extend, .float_truncate, .bit_cast => .unary,
                .float_math => .float_math,
                .check => .check,
                .call => .call,
                .function_addr, .foreign_function_addr => .function,
                .call_indirect => .indirect_call,
                .call_noreturn => .call,
                .call_indirect_noreturn => .indirect_call,
                .jump => .target,
                .branch => .branch,
                .trap => .trap,
            };
        }
    };

    pub const Payload = enum { constant, bytes, site, static, local, store, unary, binary, subspan, columnar_split, column_projection, column_transfer, field, float_math, raw_access, check, call, function, indirect_call, target, branch, trap };

    /// Which member of a value's type a `field_addr` selects: a field's or a
    /// tuple component's index, a variant payload's position, or the index of
    /// an array element a constant names. `none` where no one member is
    /// named: an element chosen at run time, a run of elements a range
    /// selects, or a part of a representation the compiler lays out itself.
    /// An address naming none is a place of its own, told apart from no
    /// other address.
    pub const Part = enum(u32) {
        none = std.math.maxInt(u32),
        _,

        pub fn at(i: u32) Part {
            std.debug.assert(i != std.math.maxInt(u32));
            return @enumFromInt(i);
        }
    };

    /// Which variant's payload a `field_addr` selects, by the variant's
    /// ordinal in its enum; `none` where the address selects no payload.
    /// A variant's payload shares its bytes with every other variant's, so
    /// the offset cannot say which one an address reads: what a call's
    /// clause ties to the `Ok` payload of its result is not in the `Err`
    /// payload, and only this tells a read of one from a read of the other.
    pub const Variant = enum(u32) {
        none = std.math.maxInt(u32),
        _,

        pub fn at(i: u32) Variant {
            std.debug.assert(i != std.math.maxInt(u32));
            return @enumFromInt(i);
        }

        pub fn index(self: Variant) u32 {
            return @intFromEnum(self);
        }
    };

    pub const FieldAddr = struct { base: InstId, offset: InstId, part: Part = .none, variant: Variant = .none };

    /// Which part of a source position a `source_site` produces.
    pub const SitePart = enum(u8) { file_address, file_length, line, column };

    /// Named rather than anonymous so a consumer can spell the type it is
    /// handed and pass it on.
    pub const FloatMath = struct {
        operation: @import("../support/float_math.zig").Operation,
        lhs: InstId,
        rhs: InstId = .none,
    };

    pub const Check = struct { value: InstId, kind: TrapKind };
    pub const Trap = struct {
        kind: TrapKind,
        message: InstId = .none,
        /// For a panic, the address of the `Location` it reports in place of
        /// the trap's own span, or none to report the span.
        location: InstId = .none,
    };

    /// A raw memory operation and the checks that make its integer address safe
    /// to turn into a pointer. Held out of line so the instruction payload stays
    /// no wider than a scalar constant. `length` is the extent paired with the
    /// address's base; loads leave `value` as none, and byte accesses leave
    /// `alignment_check` as none because every byte offset is aligned.
    pub const RawAccess = struct {
        pub const extra_len = 6;

        address: InstId,
        length: InstId = .none,
        value: InstId = .none,
        overflow_check: InstId = .none,
        bounds_check: InstId = .none,
        alignment_check: InstId = .none,
    };

    /// Which function a call names, and where its arguments begin.
    pub const Call = struct {
        func: FunctionId,
        args: ExtraIndex,
        /// A canonical constructor forms a columnar Vec from an empty
        /// header or from prepared, owned column storage.
        forms_columnar_vec: bool = false,
        // The immediately following move into a fresh, unnameable slot, if
        // lowering offered that slot to the initializer. MIR still describes
        // the call and move separately.
        initializes: InstId = .none,
    };
    pub const IndirectCall = struct { callee: InstId, args: ExtraIndex };
    pub const Subspan = struct { destination: InstId, source: InstId, start: InstId, count: InstId };
    pub const ColumnarSplit = struct { owner: InstId, index: InstId, left: InstId, right: InstId };
    pub const ColumnProjection = struct { destination: InstId, owner: InstId, ordinal: u32 };
    pub const ColumnTransfer = struct {
        value: InstId,
        collection: InstId,
        row: InstId,
        bounds: InstId,
        ordinal: ?u32,
    };

    /// Discriminated by `tag`, and read only through `Mir`'s accessors.
    pub const Data = union {
        /// Wide enough for `UInt64`'s maximum as well as `Int64`'s minimum, matching
        /// how the checker folds.
        constant: i128,
        local: LocalId,
        store: struct { local: LocalId, value: InstId },
        unary: InstId,
        binary: struct {
            lhs: InstId,
            rhs: InstId,
            transfer_reason: TransferReason = .unspecified,
        },
        subspan: Subspan,
        columnar_split: ColumnarSplit,
        column_projection: ColumnProjection,
        column_transfer: struct { operands: ExtraIndex, part: Part },
        field: FieldAddr,
        float_math: FloatMath,
        raw_access: ExtraIndex,
        check: Check,
        call: Call,
        function: FunctionId,
        indirect_call: IndirectCall,
        target: BlockId,
        branch: struct { cond: InstId, then_block: BlockId, else_block: BlockId },
        trap: Trap,
        /// Which blob of the module's pool, for `bytes_addr`.
        bytes: u32,
        /// Which part of the position, for `source_site`.
        site: SitePart,
        /// Which entry of the module's `statics`, for `static_addr`.
        static: u32,
    };
};

/// An index into a function's side array.
pub const ExtraIndex = enum(u32) {
    _,

    pub fn at(i: u32) ExtraIndex {
        return @enumFromInt(i);
    }

    pub fn index(self: ExtraIndex) u32 {
        return @intFromEnum(self);
    }
};

pub const Block = struct {
    /// Half-open range into `Mir.block_insts`.
    start: u32,
    end: u32,
    /// Every block has one, and `Mir.Builder.finish` refuses to produce a
    /// function where one does not. Storing it apart from the instruction range
    /// is what makes "a block ends in a terminator" a property of the shape
    /// rather than of the order instructions happen to be in.
    terminator: InstId,
};

pub const InstList = std.MultiArrayList(Inst);

/// A compilation unit's code: one `Mir` per function, in declaration order.
///
/// The functions are separate rather than one instruction stream with ranges,
/// because nothing reads across a function boundary and separate tables let
/// every existing per-function routine keep working unchanged.
/// Which declaration a function was lowered from, and what it was
/// instantiated with.
///
/// Monomorphisation is where a generic declaration stops existing, so this is
/// the only place the correspondence is known: after lowering there is no
/// generic function left to ask, and before it there is no answer, because
/// which instantiations exist is reachability.
pub const Origin = types_mod.Instantiation;

pub const Signedness = enum { signed, unsigned };

/// How an ordinary value is represented while it is computed.
pub const ComputationRepresentation = union(enum) {
    integer: Signedness,
    boolean,
    /// An IEEE 754 binary float of this many bits, 32 or 64.
    float: u8,
    enum_tag,
    indirect,
    code_pointer,
    data_pointer,
    unit,
    no_value,
    invalid,
};

/// How a value is represented when it occupies storage.
pub const StorageRepresentation = union(enum) {
    integer: struct { signedness: Signedness, bits: u8 },
    boolean,
    /// An IEEE 754 binary float of this many bits, 32 or 64.
    float: u8,
    enum_tag,
    bytes,
    code_pointer,
    data_pointer,
    unit,
    no_value,
    invalid,
};

pub const TypeRepresentation = struct {
    computation: ComputationRepresentation,
    storage: StorageRepresentation,
};

pub const TypeRepresentations = Table(TypeId, TypeRepresentation);

pub const ResultRole = enum { value, managed_address, none };
pub const SlotRole = enum { value, managed_address };

/// The physical slot type for one already-erased parameter type.
///
/// A `Never` parameter is representable even though no caller can produce its
/// argument. It follows the ordinary zero-sized convention by occupying a Unit
/// slot; its callable signature retains `Never`, so reading the binding still
/// terminates rather than loading this placeholder.
pub fn parameterSlotType(erased: TypeId) TypeId {
    return if (erased == .never) .unit else erased;
}

/// The role of the value a type's layout says is held: an aggregate is passed
/// and returned as the address of its bytes, everything else as the value. A
/// call's result, an indirect load's and a signature's return convention all
/// read this one answer.
pub fn valueRole(layout: Layout) ResultRole {
    return if (layout.isAggregate()) .managed_address else .value;
}

/// Whether a `read` parameter's argument is the place itself, lent where it
/// sits, rather than a value taken from it.
pub fn parameterBorrowsPlace(param: types_mod.CallableParam) bool {
    return param.convention == .read and param.stable_address;
}

/// The role of the slot a parameter arrives in. An `inout` parameter is an
/// address to write through; a `read` one is an address where it must stay
/// in place or is an aggregate, whose value is its address; everything else,
/// a `sink` included, arrives as the value. A body, a generated entry and the
/// verifier all read this one answer.
pub fn parameterSlotRole(param: types_mod.CallableParam, aggregate: bool) SlotRole {
    return switch (param.convention) {
        .inout => .managed_address,
        .read => if (parameterBorrowsPlace(param) or aggregate) .managed_address else .value,
        .sink => .value,
    };
}

/// Whether an argument for `param` is passed as an address: where its slot is
/// one, and for any aggregate, whose value is its address even when the
/// parameter takes it by `sink`. A call's arguments and a signature's
/// parameters both read this, and it reads the slot's role.
pub fn parameterArrivesByAddress(param: types_mod.CallableParam, aggregate: bool) bool {
    return aggregate or parameterSlotRole(param, aggregate) == .managed_address;
}

test "an argument arrives by address where its slot is one or it is an aggregate" {
    var param: types_mod.CallableParam = .{ .spelling = "value", .convention = .sink, .ty = .u8, .default = .absent };
    try std.testing.expect(!parameterArrivesByAddress(param, false));
    try std.testing.expect(parameterArrivesByAddress(param, true));
    param.convention = .inout;
    try std.testing.expect(parameterArrivesByAddress(param, false));
    param.convention = .read;
    param.stable_address = true;
    try std.testing.expect(parameterArrivesByAddress(param, false));
}

test "a parameter's slot is an address where it is written through, kept in place or an aggregate" {
    const read: types_mod.CallableParam = .{ .spelling = "value", .convention = .read, .ty = .u8, .default = .absent };
    try std.testing.expectEqual(SlotRole.value, parameterSlotRole(read, false));
    try std.testing.expectEqual(SlotRole.managed_address, parameterSlotRole(read, true));
    var stable = read;
    stable.stable_address = true;
    try std.testing.expectEqual(SlotRole.managed_address, parameterSlotRole(stable, false));
    var inout = read;
    inout.convention = .inout;
    try std.testing.expectEqual(SlotRole.managed_address, parameterSlotRole(inout, false));
    var sink = read;
    sink.convention = .sink;
    try std.testing.expectEqual(SlotRole.value, parameterSlotRole(sink, true));
}

pub const ResultRepresentation = union(enum) {
    none,
    computation: ComputationRepresentation,
    managed_address,
};

pub const SlotRepresentation = union(enum) {
    storage: StorageRepresentation,
    managed_address,
};

/// The one derivation of a type's computation and storage representations.
fn representationFor(
    typing: *const types_mod.Typing,
    layout: Layout,
    erased: TypeId,
) TypeRepresentation {
    if (erased.integerInfo()) |info| return .{
        .computation = .{ .integer = if (info.signed) .signed else .unsigned },
        .storage = .{ .integer = .{
            .signedness = if (info.signed) .signed else .unsigned,
            .bits = info.bits,
        } },
    };

    return switch (typing.get(erased)) {
        .boolean => .{ .computation = .boolean, .storage = .boolean },
        .float => |info| .{ .computation = .{ .float = info.bits }, .storage = .{ .float = info.bits } },
        .enum_ => if (layout.isAggregate())
            .{ .computation = .indirect, .storage = .bytes }
        else
            .{ .computation = .enum_tag, .storage = .enum_tag },
        .struct_, .array => .{ .computation = .indirect, .storage = .bytes },
        .closure => |closure| if (closure.environment == .unit)
            .{ .computation = .unit, .storage = .unit }
        else
            .{ .computation = .indirect, .storage = .bytes },
        .unit => .{ .computation = .unit, .storage = .unit },
        .never => .{ .computation = .no_value, .storage = .no_value },
        .callable => .{ .computation = .code_pointer, .storage = .code_pointer },
        .borrow => .{ .computation = .data_pointer, .storage = .data_pointer },
        .newtype, .integer => unreachable,
        // An open integer or open type left in the pool is one no recorded use
        // still names: every use was resolved before checking finished. Like a
        // parameter, it has no representation a value could have.
        .poison, .parameter, .open_integer, .open_float, .open_type, .length => .{ .computation = .invalid, .storage = .invalid },
    };
}

pub fn deriveRepresentations(
    gpa: std.mem.Allocator,
    typing: *const types_mod.Typing,
    layouts: []const Layout,
) std.mem.Allocator.Error!TypeRepresentations {
    var out = try TypeRepresentations.of(
        gpa,
        typing.pool.len,
        .{ .computation = .invalid, .storage = .invalid },
    );
    errdefer out.deinit(gpa);

    const erased = try gpa.alloc(?TypeId, typing.pool.len);
    defer gpa.free(erased);
    @memset(erased, null);

    var path: std.ArrayList(TypeId) = .empty;
    defer path.deinit(gpa);
    for (0..typing.pool.len) |i| {
        const ty = TypeId.at(@intCast(i));
        if (erased[i] != null) continue;

        path.clearRetainingCapacity();
        var at = ty;
        while (erased[at.index()] == null and typing.get(at) == .newtype) {
            try path.append(gpa, at);
            at = typing.get(at).newtype.base;
        }

        const base = erased[at.index()] orelse at;
        erased[at.index()] = base;
        while (path.pop()) |part| erased[part.index()] = base;
    }

    for (0..typing.pool.len) |i| {
        const ty = TypeId.at(@intCast(i));
        out.set(ty, representationFor(typing, layouts[i], erased[i].?));
    }
    return out;
}

/// A constant's value at one type, held as read-only data the module carries.
///
/// A borrow of a constant observes this storage, which lasts as long as the
/// program, and a read of an aggregate constant copies out of it. The value is
/// laid out once, when lowering first reaches the constant at this type.
pub const Static = struct {
    /// The type whose layout arranges the bytes.
    ty: TypeId,
    /// The scalar parts, in increasing offset order. Bytes no part covers,
    /// such as padding, are zero.
    parts: []const StaticPart,
};

/// One scalar written into a static, as a store of `ty` at `offset` writes it.
pub const StaticPart = struct {
    offset: u32,
    /// A type stored as a scalar. Its storage representation decides how many
    /// bytes the part occupies and how the value is encoded in them.
    ty: TypeId,
    value: Value,

    pub const Value = union(enum) {
        /// An integer, truth value, enum tag, or the bit representation of a
        /// float widened exactly to binary64, as for an ordinary constant.
        constant: i128,
        /// The address of a blob of the module's `bytes`, as an integer. A
        /// `Str` constant holds one for the text it views.
        bytes: u32,
    };
};

/// Physical layouts reached by concrete MIR. All functions using the same
/// logical array type in columnar storage share its field and extent facts.
pub const ColumnLayouts = struct {
    entries: std.AutoHashMapUnmanaged(TypeId, types_mod.ColumnarArrayLayout) = .empty,

    pub fn derive(gpa: std.mem.Allocator, typing: *const types_mod.Typing, functions: []const Mir) (std.mem.Allocator.Error || error{InvalidColumnarType})!ColumnLayouts {
        var result: ColumnLayouts = .{};
        errdefer result.deinit(gpa);
        try result.collect(gpa, typing, functions);
        return result;
    }

    pub fn collect(self: *ColumnLayouts, gpa: std.mem.Allocator, typing: *const types_mod.Typing, functions: []const Mir) (std.mem.Allocator.Error || error{InvalidColumnarType})!void {
        for (functions) |*f| {
            const result = f.returnStorage();
            if (collectionForwardingRole(typing, result) == null)
                try self.require(gpa, typing, result);
            // A parameter can forward an existing observation or managed
            // address. An aggregate descriptor can also have a slot of its
            // own, including a parameter taken by sink.
            for (f.locals, f.slot_arrays, 0..) |ty, mode, i| {
                const storage: types_mod.StorageType = .{ .ty = ty, .array = mode };
                const slot_role = f.slotRoleOf(.at(@intCast(i)));
                if (collectionForwardingRole(typing, storage)) |role| {
                    if (slot_role == .value and role == .managed_address) continue;
                    const forwarded_slot: SlotRole = if (role == .value) .value else .managed_address;
                    if (i < f.param_count and slot_role == forwarded_slot) continue;
                }
                try self.require(gpa, typing, storage);
            }
            for (f.insts.items(.ty), f.insts.items(.array_storage), f.insts.items(.tag), f.insts.items(.result_role)) |ty, mode, tag, role| {
                const storage: types_mod.StorageType = .{ .ty = ty, .array = mode };
                // A borrow of a verified address carries that address and
                // its checked referent layout through the value ABI.
                const forwards_observation = tag == .borrow and role == .value;
                if ((tag == .load or tag == .call or tag == .call_indirect or forwards_observation) and
                    collectionForwardingRole(typing, storage) == role) continue;
                // The verifier checks the base, named variant and displacement
                // of a projected payload against the canonical sum layout.
                if (tag == .field_addr and role == .managed_address and
                    typing.columnarCollectionStorageLayout(storage) != null) continue;
                if (tag == .addr_of and role == .managed_address and
                    collectionForwardingRole(typing, storage) == .managed_address) continue;
                // Observing a collection reads the address already carried by its
                // typed pointer. The verifier checks referent type and layout
                // against the operand before the address can be used.
                if (tag == .observe and role == .managed_address and
                    collectionForwardingRole(typing, storage) == .managed_address) continue;
                try self.require(gpa, typing, storage);
            }
        }
    }

    /// Static aggregates can contain declared columnar fields even when no
    /// function projects their addresses. Walk each owned type once for the
    /// physical layouts needed to verify those bytes.
    pub fn collectStatics(self: *ColumnLayouts, gpa: std.mem.Allocator, typing: *const types_mod.Typing, statics: []const Static) (std.mem.Allocator.Error || error{InvalidColumnarType})!void {
        var pending: std.ArrayList(TypeId) = .empty;
        defer pending.deinit(gpa);
        var seen: std.AutoHashMapUnmanaged(TypeId, void) = .empty;
        defer seen.deinit(gpa);
        for (statics) |value| try pending.append(gpa, value.ty);
        while (pending.pop()) |ty| {
            if (ty.index() >= typing.pool.len or (try seen.getOrPut(gpa, ty)).found_existing) continue;
            if (typing.get(ty) == .struct_) {
                for (0..typing.fieldCount(ty)) |ordinal| {
                    const storage = typing.fieldStorage(ty, @intCast(ordinal));
                    try self.require(gpa, typing, storage);
                }
            }
            var parts = typing.ownedParts(ty);
            while (parts.next()) |part| try pending.append(gpa, part);
        }
    }

    fn collectionForwardingRole(typing: *const types_mod.Typing, storage: types_mod.StorageType) ?ResultRole {
        if (!storage.array.isGrowableColumnar() or typing.growableColumnarMode(storage.ty) != storage.array) return null;
        return if (typing.get(storage.ty) == .borrow) .value else .managed_address;
    }

    fn require(self: *ColumnLayouts, gpa: std.mem.Allocator, typing: *const types_mod.Typing, storage: types_mod.StorageType) (std.mem.Allocator.Error || error{InvalidColumnarType})!void {
        switch (storage.array) {
            .ordinary => return,
            .columnar => {},
            .columnar_range, .columnar_vec => return error.InvalidColumnarType,
        }
        var referent = storage.ty;
        while (referent.index() < typing.pool.len) {
            const ty = typing.get(referent);
            if (ty != .borrow) {
                while (true) {
                    _ = try self.getOrNote(gpa, typing, referent);
                    const element = typing.get(referent).array.element;
                    if (typing.get(element) != .array) return;
                    referent = element;
                }
            }
            // A checked observation type is interned after its referent.
            // Also bound the walk when validating malformed MIR.
            if (ty.borrow.referent.index() >= referent.index()) return error.InvalidColumnarType;
            referent = ty.borrow.referent;
        }
        return error.InvalidColumnarType;
    }

    pub fn getOrNote(self: *ColumnLayouts, gpa: std.mem.Allocator, typing: *const types_mod.Typing, ty: TypeId) (std.mem.Allocator.Error || error{InvalidColumnarType})!types_mod.ColumnarArrayLayout {
        if (self.entries.get(ty)) |layout| return layout;
        if (ty.index() >= typing.pool.len) return error.InvalidColumnarType;
        const layout = try typing.columnarArrayLayout(gpa, ty) orelse return error.InvalidColumnarType;
        errdefer gpa.free(layout.columns);
        try self.entries.put(gpa, ty, layout);
        return layout;
    }

    pub fn deinit(self: *ColumnLayouts, gpa: std.mem.Allocator) void {
        var values = self.entries.valueIterator();
        while (values.next()) |layout| gpa.free(layout.columns);
        self.entries.deinit(gpa);
    }
};

pub const Module = struct {
    pub const GpuRowAdapter = struct {
        function: FunctionId,
        source: FunctionId,
    };

    /// Extent of the producing compilation's retained FileId domain. This
    /// validates references, not source bytes/spans. Required for overrides;
    /// modules without overrides may leave the extent unavailable.
    source_file_count: ?u32 = null,
    functions: []Mir,
    /// Whether each function is defined elsewhere, one flag per function.
    ///
    /// An `extern` is called like any other function and defined by nothing
    /// here, so the backend emits the call and not the body. Carried beside
    /// the names rather than asked of the tree, because the backend has no
    /// tree.
    external: []const bool,
    /// The canonical zeroed allocator, retained as an ordinary nullable call.
    zeroed_allocator: FunctionId = .none,
    /// The certified numerical-function image selector, generated by the backend.
    gpu_function: FunctionId = .none,
    gpu_scan_words: FunctionId = .none,
    gpu_reduce_function: FunctionId = .none,
    gpu_zip_uniform_function: FunctionId = .none,
    gpu_zip_uniform_pair_function: FunctionId = .none,
    gpu_zip_uniform_triple_function: FunctionId = .none,
    scalar_recording_decl: node.DeclId = .none,
    gpu_unary_typed_decl: node.DeclId = .none,
    gpu_map_split_typed_decl: node.DeclId = .none,
    /// Resolved private standard-library semantic activation body.
    gpu_gelu_pair: FunctionId = .none,
    /// Resolved inverse-deviation callback shared by portable and fused row normalization.
    gpu_layer_norm_inverse: FunctionId = .none,
    /// Resolved private softmax Jacobian element callback.
    gpu_softmax_adjoint: FunctionId = .none,
    /// Resolved scalar operations for the fused ordered softmax row.
    gpu_softmax_forward: FunctionId = .none,
    /// Resolved ordinary Float32 addition used for compensated axis sums.
    gpu_add_elements: FunctionId = .none,
    gpu_binary_typed_decl: node.DeclId = .none,
    gpu_matmul_map_typed_decl: node.DeclId = .none,
    gpu_map_reduce_typed_decl: node.DeclId = .none,
    gpu_map_chain_typed_decl: node.DeclId = .none,
    gpu_zip_map_typed_decl: node.DeclId = .none,
    gpu_pair_wrappers: []const node.DeclId = &.{},
    gpu_matmul_function: FunctionId = .none,
    gpu_function_f64: FunctionId = .none,
    gpu_reduce_function_f64: FunctionId = .none,
    gpu_matmul_function_f64: FunctionId = .none,
    /// What each of them is published as, or an empty name where nothing
    /// outside reaches it.
    ///
    /// The name rather than a flag beside one: whether something outside
    /// reaches a function and what it is called out there are one question,
    /// and a flag with a name beside it is two places that can disagree about
    /// a symbol the linker reads once.
    ///
    /// Empty throughout a program: the one symbol anything outside calls is
    /// the entry wrapper, and every other body has all its callers in hand. A
    /// library is the case that is not true of -- it exists to be called from
    /// outside -- so what it publishes has to survive an optimiser that would
    /// otherwise see a body nothing references.
    exported_as: []const []const u8 = &.{},
    /// Every distinct blob of bytes the module's code names, in the order they
    /// were first reached. Interned by content: a literal written twice is one
    /// blob, and a generic body emitted per instantiation names the same one
    /// each time.
    ///
    /// Nothing can observe the sharing. What indexes this is an address inside
    /// an `opaque` structure, so no program reads it and none can tell two
    /// blobs apart by identity.
    bytes: []const []const u8,
    /// The read-only data `static_addr` names, in the order lowering first
    /// reached each one. One entry per constant and type that a function
    /// reads, so a constant read nowhere is not emitted.
    statics: []const Static = &.{},
    /// What each function is called in the emitted code.
    ///
    /// Spelled in the alphabet `support/symbol.zig` states, and owned by the module: the
    /// only producer is lowering, which mints one per instantiation and hands
    /// it over.
    names: [][]const u8,
    /// Where each function came from, indexed alongside `functions`.
    origins: []const Origin,
    /// Source functions represented by generated typed GPU row adapters.
    gpu_row_adapters: []const GpuRowAdapter = &.{},
    /// The type table this module's code refers to, as lowering left it.
    ///
    /// Lowering interns instantiations the checker never saw, so the pool a
    /// module's handles index is not the one the checker finished with.
    /// `layouts` is derived from this; carrying the table itself is what
    /// lets a reader ask what a handle *is* rather than only how wide it is.
    types: types_mod.Typing = .{
        .pool = &.{},
        .variants = .empty,
        .fields = .empty,
        .expr_types = &.{},
        .binding_types = .empty,
        .decl_returns = .empty,
    },
    /// How every type is computed and stored, indexed by `TypeId`.
    representations: TypeRepresentations = .empty,
    /// How wide each type is, indexed by `TypeId`.
    ///
    /// A table travelling with the module rather than recomputed by a backend.
    /// It answers arrangement; `representations` answers how those bytes cross
    /// computation and storage boundaries. Neither consumer derives either
    /// answer from the type pool.
    layouts: []const Layout,
    column_layouts: ColumnLayouts = .{},
    /// The exact prelude `Str` type a panic message must carry.
    panic_message_type: TypeId = .poison,
    /// The exact prelude `Location` type a panic's reported place must carry.
    panic_location_type: TypeId = .poison,
    /// Which one the runtime calls, or `.none` where nothing does.
    ///
    /// A library has no entry point and may not declare one, so there is no
    /// function to wrap and the module holds none. Sentinel rather than the
    /// first function, because an index that is always valid is one every
    /// reader believes: the wrapper called whatever happened to be lowered
    /// first, and emitted a call to it with the arity of `main`.
    entry: FunctionId,

    /// The one place a table this module owns is reached by the handle keying
    /// it, so each table's cover is checked once rather than wherever someone
    /// happens to index.
    ///
    /// Every one of those covers holds by ordering in lowering rather than by
    /// construction here, and the ordering is a property of code a reader of a
    /// module cannot see. So the check is written out rather than left to
    /// indexing: the distributed build is compiled with safety off, where the
    /// bounds check indexing would carry is deleted, and a read past the end
    /// returns whatever follows the allocation as if the module held it. An
    /// invariant enforced only in a build nobody runs is not enforced, so
    /// these hold in every build.
    ///
    /// The panic names the handle and the extent, because the two numbers are
    /// what says which side of the boundary the defect is on: a handle just
    /// past a plausible length is a pass that appended after the table was
    /// built, and a wild one is a handle read from the wrong payload.
    fn entryOf(
        comptime T: type,
        table: []const T,
        kind: []const u8,
        holding: []const u8,
        i: u32,
    ) *const T {
        if (i >= table.len) std.debug.panic(
            "compiler defect: {s} {d} has no {s}, and the table holds {d}",
            .{ kind, i, holding, table.len },
        );
        return &table[i];
    }

    /// The arrangement of a type. The one way `layouts` is read.
    ///
    /// The table is as long as the pool the module carries: lowering allocates
    /// it from the pool it finished with, once the last instantiation has been
    /// interned. A pass interning a type after the table is allocated leaves a
    /// handle past the end, and nothing about the types involved would say so.
    ///
    /// Answering "a scalar in a register" for an uncovered handle would be
    /// worse than the panic: it gives a twenty-four-byte structure an
    /// eight-byte slot and writes sixteen bytes past it, turning a crash into
    /// a miscompile. Reading past the table is worse again -- a layout
    /// assembled from arbitrary bytes decides a slot's width, a load's width
    /// and a blit's size.
    pub fn layoutOf(self: *const Module, ty: TypeId) Layout {
        return entryOf(Layout, self.layouts, "type", "layout", @intFromEnum(ty)).*;
    }

    pub fn layoutOfStorage(self: *const Module, storage: types_mod.StorageType) Layout {
        return self.findStorageLayout(storage) orelse
            std.debug.panic("compiler defect: type {d} has no {s} storage layout", .{ storage.ty.index(), @tagName(storage.array) });
    }

    pub fn findStorageLayout(self: *const Module, storage: types_mod.StorageType) ?Layout {
        if (storage.array.isGrowableColumnar()) return self.types.storageLayout(storage);
        // A borrow stores a word. Its layout metadata describes the object
        // reached through that word.
        if (storage.array == .ordinary or self.types.get(storage.ty) == .borrow) return self.layoutOf(storage.ty);
        const layout = self.column_layouts.entries.get(storage.ty) orelse return null;
        return layout.storage;
    }

    pub fn representationOf(self: *const Module, ty: TypeId) TypeRepresentation {
        return self.representations.get(ty);
    }

    pub fn resultRepresentationOf(self: *const Module, mir: *const Mir, id: InstId) ResultRepresentation {
        return switch (mir.resultRoleOf(id)) {
            .none => .none,
            .managed_address => .managed_address,
            .value => .{ .computation = self.representationOf(mir.typeOf(id)).computation },
        };
    }

    pub fn slotRepresentationOf(self: *const Module, mir: *const Mir, local: LocalId) SlotRepresentation {
        return switch (mir.slotRoleOf(local)) {
            .managed_address => .managed_address,
            .value => .{ .storage = self.representationOf(mir.locals[local.index()]).storage },
        };
    }

    /// How much storage a local needs: as much as the widest single access made
    /// to its recorded physical representation.
    ///
    /// Stated here rather than in a backend because this is also the extent the
    /// verifier bounds accesses against. Both consumers reach the answer in
    /// O(1): the local role and type representation are indexed tables, and only
    /// aggregate bytes consult the indexed canonical layout.
    pub fn slotExtentOf(self: *const Module, mir: *const Mir, local: LocalId) u32 {
        return switch (self.slotRepresentationOf(mir, local)) {
            .managed_address => Layout.word,
            .storage => |storage| switch (storage) {
                .integer => |integer| @as(u32, integer.bits) / 8,
                .boolean => 1,
                .enum_tag => Layout.tag_width,
                .float => |bits| @as(u32, bits) / 8,
                .unit, .code_pointer, .data_pointer => Layout.word,
                .bytes => self.layoutOfStorage(mir.slotStorageOf(local)).size,
                .no_value => std.debug.panic("compiler defect: a Never value cannot occupy a slot", .{}),
                .invalid => std.debug.panic(
                    "compiler defect: slot ${d} has an invalid storage representation",
                    .{local.index()},
                ),
            },
        };
    }

    /// The alignment paired with `slotExtentOf`, from the same recorded slot
    /// representation and canonical aggregate layout.
    pub fn slotAlignmentOf(self: *const Module, mir: *const Mir, local: LocalId) u32 {
        return switch (self.slotRepresentationOf(mir, local)) {
            .managed_address => Layout.word,
            .storage => |storage| switch (storage) {
                .integer => |integer| @as(u32, integer.bits) / 8,
                .boolean => 1,
                .enum_tag => Layout.tag_width,
                .float => |bits| @as(u32, bits) / 8,
                .unit, .code_pointer, .data_pointer => Layout.word,
                .bytes => self.layoutOfStorage(mir.slotStorageOf(local)).alignment,
                .no_value => std.debug.panic("compiler defect: a Never value cannot occupy a slot", .{}),
                .invalid => std.debug.panic(
                    "compiler defect: slot ${d} has an invalid storage representation",
                    .{local.index()},
                ),
            },
        };
    }

    /// What a handle was lowered to. The one way `functions` is reached by
    /// handle; a pass wanting all of them iterates the field.
    ///
    /// The table is as long as the queue of instantiations, because lowering's
    /// drain loop runs to exhaustion while claiming a handle appends behind
    /// the cursor. That is a property of one loop in one file, and a caller
    /// resolving a call's callee -- to ask what it returns, and so which
    /// convention the call uses -- has no way to see it.
    pub fn functionOf(self: *const Module, f: FunctionId) *const Mir {
        return entryOf(Mir, self.functions, "function", "lowered body", f.index());
    }

    /// Marks every type the emitted code names, for each function.
    ///
    /// Three arrays and one question: a signature names its return type, a
    /// slot names what it holds, and an instruction names what it produces.
    /// Callers walked the three separately -- the emitter deciding what to
    /// declare, the dump deciding what to print -- so a fourth place a
    /// function names a type is added to whichever scan its author was looking
    /// at. Update one and not the other and the dump names a type it never
    /// declares, or the emitted file references a `:t` it never defined.
    ///
    /// Marks rather than answers, because both callers want the whole set and
    /// one of them closes over it afterwards.
    pub fn markNamedTypes(self: *const Module, held: []bool) void {
        for (self.functions) |*f| {
            var named = f.namedTypes();
            while (named.next()) |n| held[@intFromEnum(n.ty)] = true;
        }
    }

    /// Whether the callee reaches argument `i` through the address it is
    /// handed, and therefore how many bytes the caller must lend.
    ///
    /// Two ways that happens and one question. A parameter written back
    /// through holds an address whatever its type; one too wide for a register
    /// arrives as an address the callee copies out of. Either way the callee
    /// reads the parameter's own width out of memory the caller owns.
    ///
    /// A slot role answers the first alone -- it is not the same question as
    /// holding an address is not the same question as being held in memory.
    /// The emitter asked both and the check holding a caller to it asked one,
    /// so the check was off for exactly the parameters the emitter copies.
    pub fn arrivesByAddress(self: *const Module, f: *const Mir, i: usize) bool {
        if (i >= f.param_count) return false;
        const local = LocalId.at(@intCast(i));
        if (f.slotRoleOf(local) == .managed_address) return true;
        return self.layoutOfStorage(f.slotStorageOf(local)).isAggregate();
    }

    /// Whether a function hands its result back through storage the caller
    /// owns, rather than in a register.
    ///
    /// Stated here because two passes must agree on it and neither may be the
    /// one that decides: the backend writes the convention into the emitted
    /// signature, and the verifier holds the emitted code to it. Asking a
    /// return type twice is two answers that drift, and this is exactly where
    /// they had: the entry point returns a word whatever its type says, so a
    /// verifier reading only `return_type` switched its frame-escape check off
    /// for the one function whose convention the emitter overrides.
    ///
    /// The entry point is the exception, and it is not a property of its type.
    /// The runtime calls it and reads a byte, so its result is a register no
    /// matter how wide the type would otherwise be -- which is why the question
    /// takes a handle rather than a type.
    pub fn returnsIndirectly(self: *const Module, f: FunctionId) bool {
        if (f == self.entry) return false;
        return valueRole(self.layoutOfStorage(self.functionOf(f).returnStorage())) == .managed_address;
    }

    /// Whether a callable whose result is `result` hands it back through
    /// storage the caller owns under the ordinary ABI for that type.
    pub fn returnsByAddress(self: *const Module, result: TypeId) bool {
        return valueRole(self.layoutOf(result)) == .managed_address;
    }

    /// Whether an argument for `param` is passed as an address, by its
    /// declared type: `parameterArrivesByAddress` read from the layouts this
    /// module holds. A call through a callable value reads it from the
    /// signature, because it has no function to ask.
    pub fn parameterByAddress(self: *const Module, param: types_mod.CallableParam) bool {
        return parameterArrivesByAddress(param, self.layoutOfStorage(param.physicalStorage(&self.types)).isAggregate());
    }

    /// The role required by a direct body's parameter and physical slot.
    pub fn parameterSlotRoleOf(self: *const Module, param: types_mod.CallableParam, storage: types_mod.StorageType) ?SlotRole {
        const layout = self.findStorageLayout(storage) orelse return null;
        return parameterSlotRole(param, layout.isAggregate());
    }

    /// The signature an indirect call goes through: the callable type of the
    /// value it calls.
    pub fn indirectSignatureOf(self: *const Module, f: *const Mir, id: InstId) types_mod.CallableSignature {
        return self.types.get(f.typeOf(f.indirectCallOf(id).callee)).callable;
    }

    /// Whether an indirect call's result comes back through caller storage.
    pub fn indirectReturnsByAddress(self: *const Module, f: *const Mir, id: InstId) bool {
        const storage = self.indirectSignatureOf(f, id).physicalResult(&self.types);
        return valueRole(self.layoutOfStorage(storage)) == .managed_address;
    }

    /// What the outside world links against for this function, or null where
    /// nothing does.
    ///
    /// Null everywhere in a program, so nothing about how one is emitted
    /// changes there.
    pub fn exportedNameOf(self: *const Module, f: FunctionId) ?[]const u8 {
        if (self.exported_as.len == 0) return null;
        const name = entryOf([]const u8, self.exported_as, "function", "export", f.index()).*;
        return if (name.len == 0) null else name;
    }

    /// Whether this function is defined somewhere this compiler did not read.
    pub fn gpuSelector(self: *const Module, kind: types_mod.GpuSelectorKind) FunctionId {
        return switch (kind) {
            .map => self.gpu_function,
            .scan_words => self.gpu_scan_words,
            .reduce => self.gpu_reduce_function,
            .zip_uniform => self.gpu_zip_uniform_function,
            .zip_uniform_pair => self.gpu_zip_uniform_pair_function,
            .zip_uniform_triple => self.gpu_zip_uniform_triple_function,
            .matmul => self.gpu_matmul_function,
            .map_f64 => self.gpu_function_f64,
            .reduce_f64 => self.gpu_reduce_function_f64,
            .matmul_f64 => self.gpu_matmul_function_f64,
            .zip_words, .map_typed, .zip_typed, .matmul_map_typed, .map_reduce_typed, .map_chain_typed, .zip_map_typed, .map_split_typed => .none,
        };
    }

    /// Ordinary function addresses in first-occurrence order, with each
    /// target visited once. Both scalar recording and device image admission
    /// consume this fact from verified MIR.
    pub fn addressTakenFunctions(self: *const Module, gpa: std.mem.Allocator) ![]FunctionId {
        const seen = try gpa.alloc(bool, self.functions.len);
        defer gpa.free(seen);
        @memset(seen, false);
        var result: std.ArrayList(FunctionId) = .empty;
        errdefer result.deinit(gpa);
        for (self.functions) |*body| {
            for (body.insts.items(.tag), 0..) |tag, i| {
                if (tag != .function_addr) continue;
                const target = body.functionOf(InstId.at(@intCast(i)));
                if (seen[target.index()]) continue;
                seen[target.index()] = true;
                try result.append(gpa, target);
            }
        }
        return result.toOwnedSlice(gpa);
    }

    pub fn scalarRecordingSelector(self: *const Module, id: FunctionId) bool {
        return self.scalar_recording_decl != .none and id.index() < self.origins.len and
            self.origins[id.index()].decl == self.scalar_recording_decl;
    }

    pub fn typedGpuSelector(self: *const Module, id: FunctionId) ?types_mod.GpuSelectorKind {
        if (id.index() >= self.origins.len) return null;
        const declared = self.origins[id.index()].decl;
        if (declared == .none) return null;
        if (declared == self.gpu_unary_typed_decl) return .map_typed;
        if (declared == self.gpu_map_split_typed_decl) return .map_split_typed;
        if (declared == self.gpu_binary_typed_decl) return .zip_typed;
        if (declared == self.gpu_matmul_map_typed_decl) return .matmul_map_typed;
        if (declared == self.gpu_map_reduce_typed_decl) return .map_reduce_typed;
        if (declared == self.gpu_map_chain_typed_decl) return .map_chain_typed;
        if (declared == self.gpu_zip_map_typed_decl) return .zip_map_typed;
        return null;
    }

    pub fn hasGpuPairSelectors(self: *const Module) bool {
        return self.gpu_map_reduce_typed_decl != .none or self.gpu_map_chain_typed_decl != .none or self.gpu_zip_map_typed_decl != .none;
    }

    pub fn hasGpuSelectors(self: *const Module) bool {
        if (self.gpu_unary_typed_decl != .none or self.gpu_map_split_typed_decl != .none or self.gpu_binary_typed_decl != .none or self.gpu_matmul_map_typed_decl != .none or self.hasGpuPairSelectors()) return true;
        for (std.enums.values(types_mod.GpuSelectorKind)) |kind| {
            if (self.gpuSelector(kind) != .none) return true;
        }
        return false;
    }

    pub fn isExternal(self: *const Module, f: FunctionId) bool {
        return self.external[f.index()];
    }

    /// The symbol lowering recorded for this function.
    pub fn nameOf(self: *const Module, f: FunctionId) []const u8 {
        return entryOf([]const u8, self.names, "function", "symbol", f.index()).*;
    }

    /// Which declaration a handle was lowered from, and at which arguments. The
    /// one way `origins` is read.
    ///
    /// Covered by the same drain loop `functionOf` names. What follows a read
    /// past the end is a `decl` that indexes the syntax tree and an `args` whose
    /// pointer and length are read from past the allocation, so an uncovered
    /// handle renders some other declaration under this one's name rather than
    /// stopping.
    pub fn originOf(self: *const Module, f: FunctionId) Origin {
        return entryOf(Origin, self.origins, "function", "origin", f.index()).*;
    }

    pub fn deinit(self: *Module, gpa: std.mem.Allocator) void {
        for (self.functions) |*f| f.deinit(gpa);
        gpa.free(self.functions);
        for (self.bytes) |blob| gpa.free(blob);
        gpa.free(self.bytes);
        for (self.statics) |entry| gpa.free(entry.parts);
        gpa.free(self.statics);
        // The symbols themselves, not just the array holding them: lowering
        // spells each one and hands it over, and nothing else refers to it.
        for (self.names) |n| gpa.free(n);
        gpa.free(self.names);
        gpa.free(self.external);
        // The published names too, for the reason the symbols above are freed:
        // lowering spells each one and hands it over. An unexported function
        // holds an empty name, which was never allocated.
        for (self.exported_as) |n| if (n.len > 0) gpa.free(n);
        gpa.free(self.exported_as);
        for (self.origins) |o| {
            gpa.free(o.args);
            gpa.free(o.impl_args);
        }
        gpa.free(self.origins);
        gpa.free(self.gpu_pair_wrappers);
        gpa.free(self.gpu_row_adapters);
        self.representations.deinit(gpa);
        self.types.deinit(gpa);
        self.column_layouts.deinit(gpa);
        gpa.free(self.layouts);
        self.* = undefined;
    }
};

/// Machine-independent code for one function: explicit blocks, explicit
/// temporaries, explicit checks. The first representation whose control flow is
/// explicit, which is what distinguishes it from everything above it.
/// Where a function names a type, and which position it is.
///
/// Positions rather than a flat list, because the two readers want different
/// things from the same walk: the emitter marks each type as held, and the
/// verifier says which position was undescribed. A message is what differs;
/// the enumeration is not.
pub const NamedType = struct {
    ty: TypeId,
    at: union(enum) {
        returned,
        slot: u32,
        inst: InstId,
    },
};

/// Every position a function names a type at.
///
/// One enumeration, because "where does a function name a type" is one
/// question. It was walked twice -- once to mark what the emitted module
/// declares, once to check every type is described -- and a position added to
/// one walk and not the other is either a type the backend declares that
/// nothing verified, or one the verifier demands that nothing emits.
pub const NamedTypes = struct {
    f: *const Mir,
    at: u32 = 0,

    pub fn next(self: *NamedTypes) ?NamedType {
        const locals = self.f.locals.len;
        const i = self.at;
        self.at += 1;

        if (i == 0) return .{ .ty = self.f.return_type, .at = .returned };
        if (i == 1) return .{ .ty = self.f.signature, .at = .returned };
        if (i <= locals + 1) {
            const k: u32 = @intCast(i - 2);
            return .{ .ty = self.f.locals[k], .at = .{ .slot = k } };
        }

        const k = i - 2 - locals;
        const tys = self.f.insts.items(.ty);
        if (k >= tys.len) return null;
        return .{ .ty = tys[k], .at = .{ .inst = InstId.at(@intCast(k)) } };
    }
};

/// A compiler-generated counted index loop, with a checked CFG witness.
/// Its subtree is a depth-first interval, so containment is answered in O(1).
pub const IndexLoopId = enum(u32) {
    none = std.math.maxInt(u32),
    _,
    pub fn at(value: u32) IndexLoopId {
        return @enumFromInt(value);
    }
    pub fn index(self: IndexLoopId) u32 {
        return @intFromEnum(self);
    }
};

pub const IndexLoop = struct {
    parent: IndexLoopId,
    past_last: u32 = 0,
    /// Generated by native Matrix multiplication for its ordered inner axis.
    floating_matrix_contraction: bool = false,
    initialize: InstId,
    position: InstId,
    limit: InstId,
    step: InstId = .none,
    header: BlockId,
    body: BlockId,
    exit: BlockId,
};

/// A source loop backedge carrying an explicit array code-generation request.
/// This is a vectorization hint, not a bound, independence or aliasing proof.
pub const LoopRequest = struct { header: BlockId, latch: BlockId };

/// A logical unary numeric source invocation inside a source cycle. The
/// representative latch is independent of an explicit vectorization request.
/// Hidden closure arguments do not change the logical signature. Membership
/// permits a callsite inlining request, not purity, aliasing or check erasure.
pub const LoopCall = struct { header: BlockId, latch: BlockId, call: InstId };

pub const BooleanReduction = enum { all, any };

pub const Mir = struct {
    /// Authored instruction files differing from an entry's normal source
    /// context, in strictly increasing instruction order.
    instruction_sources: []const InstructionSource = &.{},
    loop_requests: []const LoopRequest = &.{},
    loop_calls: []const LoopCall = &.{},
    /// A proved read-only Boolean array reduction in a SIMD input context.
    boolean_reduction: ?BooleanReduction = null,
    index_loops: []const IndexLoop = &.{},
    block_index_loops: []const IndexLoopId = &.{},
    insts: InstList.Slice,
    /// The instructions of every block, concatenated; each block holds a range.
    block_insts: []const InstId,
    blocks: []const Block,
    /// The type of each local, indexed by `LocalId`.
    locals: []const TypeId,
    entry: BlockId,
    /// Runs held out of line. A call stores its count then its arguments; a raw
    /// access stores the six fields of `Inst.RawAccess` in declaration order.
    /// A column transfer stores its collection, index, bounds check and value.
    extra: []const InstId,
    /// How many of the leading slots are parameters. A parameter arrives in a
    /// slot like a binding does, so the body reads one the same way, and the
    /// backend needs to know which slots to fill on entry.
    param_count: u32,
    /// What every local's slot holds, indexed alongside `locals`.
    slot_roles: []const SlotRole,
    slot_arrays: []const types_mod.ArrayStorage,
    /// The file the function was written in.
    ///
    /// The default source file keeps ordinary instruction spans compact.
    /// Sparse `instruction_sources` rows retain authored instructions imported
    /// into an entry or generated body; consumers use `instructionLocation`.
    file: FileId,
    /// What the function yields.
    ///
    /// Held per function rather than looked up from the tree, because a value
    /// too wide for a register is returned by a different convention and the
    /// backend has to know which one at both ends of a call.
    return_type: TypeId,
    return_array: types_mod.ArrayStorage,
    /// The exact substituted structural callable signature of this body.
    signature: TypeId,
    /// Which call instruction each written call expression lowered to. A
    /// reader pairing source calls with their callees reads this rather than
    /// matching spans, which a spliced body gives to every instruction it
    /// holds.
    call_sites: []const CallSite,

    pub const InstructionSource = struct { instruction: InstId, file: FileId };

    /// One source query for diagnostics, runtime sites and debug emission.
    pub fn instructionLocation(self: *const Mir, instruction: InstId) Loc {
        var low: usize = 0;
        var high = self.instruction_sources.len;
        while (low < high) {
            const middle = low + (high - low) / 2;
            if (self.instruction_sources[middle].instruction.index() < instruction.index()) low = middle + 1 else high = middle;
        }
        const file = if (low < self.instruction_sources.len and self.instruction_sources[low].instruction == instruction)
            self.instruction_sources[low].file
        else
            self.file;
        return .{ .file = file, .span = self.spanOf(instruction) };
    }

    pub const CallSite = struct { expr: node.ExprId, call: InstId };

    pub fn deinit(self: *Mir, gpa: std.mem.Allocator) void {
        gpa.free(self.instruction_sources);
        gpa.free(self.loop_requests);
        gpa.free(self.loop_calls);
        gpa.free(self.index_loops);
        gpa.free(self.block_index_loops);
        gpa.free(self.call_sites);
        self.insts.deinit(gpa);
        gpa.free(self.block_insts);
        gpa.free(self.blocks);
        gpa.free(self.locals);
        gpa.free(self.slot_roles);
        gpa.free(self.slot_arrays);
        gpa.free(self.extra);
        self.* = undefined;
    }

    /// Checks that an instruction's tag names the payload about to be read.
    ///
    /// `Inst.Data` is a plain union: which member holds a value is decided by
    /// `tag` and by nothing stored beside it, so reading the wrong member does
    /// not fail -- it reinterprets one payload's bytes as another's. A
    /// `constant` read as a `store` yields a `LocalId` built from the low bits
    /// of an integer literal, which then indexes the local table; a `branch`
    /// read as a `call` yields an index into the side array holding the
    /// arguments, and the length found there decides how long a slice of it a
    /// caller is handed.
    ///
    /// So it is checked in every build. The distributed build is compiled with
    /// safety off, where both the assertion that would name the mismatch and
    /// the bounds check that would catch what the misread id goes on to do are
    /// deleted -- leaving an out-of-range slot number in the emitted code, or a
    /// slice of arbitrary length over the side array.
    ///
    /// The question asked is which member, not which tag: two tags sharing a
    /// payload are interchangeable here and a reader that accepted only one of
    /// them would be stating the union's shape a second time.
    fn expectPayload(self: *const Mir, i: InstId, p: Inst.Payload) void {
        const tag = self.tagOf(i);
        if (tag.payload() != p) std.debug.panic(
            "compiler defect: instruction {d} is {s}, read as {s}",
            .{ i.index(), @tagName(tag), @tagName(p) },
        );
    }

    /// The function a call names, and its arguments.
    pub fn callOf(self: *const Mir, i: InstId) struct {
        func: FunctionId,
        args: []const InstId,
        initializes: InstId,
        forms_columnar_vec: bool,
    } {
        self.expectPayload(i, .call);
        const c = self.insts.items(.data)[i.index()].call;
        const at = c.args.index();
        const n = self.extra[at].index();
        return .{
            .func = c.func,
            .args = self.extra[at + 1 ..][0..n],
            .initializes = c.initializes,
            .forms_columnar_vec = c.forms_columnar_vec,
        };
    }

    pub fn subspanOf(self: *const Mir, i: InstId) Inst.Subspan {
        self.expectPayload(i, .subspan);
        return self.insts.items(.data)[i.index()].subspan;
    }

    pub fn columnarSplitOf(self: *const Mir, i: InstId) Inst.ColumnarSplit {
        self.expectPayload(i, .columnar_split);
        return self.insts.items(.data)[i.index()].columnar_split;
    }

    pub fn columnProjectionOf(self: *const Mir, i: InstId) Inst.ColumnProjection {
        self.expectPayload(i, .column_projection);
        return self.insts.items(.data)[i.index()].column_projection;
    }

    pub fn columnTransferOf(self: *const Mir, i: InstId) Inst.ColumnTransfer {
        const operands = self.columnTransferOperands(i).?;
        const part = self.insts.items(.data)[i.index()].column_transfer.part;
        return .{
            .collection = operands[0],
            .row = operands[1],
            .bounds = operands[2],
            .value = operands[3],
            .ordinal = if (part == .none) null else @intFromEnum(part),
        };
    }

    pub fn columnTransferOperands(self: *const Mir, i: InstId) ?*const [4]InstId {
        self.expectPayload(i, .column_transfer);
        const at = self.insts.items(.data)[i.index()].column_transfer.operands.index();
        if (at > self.extra.len or self.extra.len - at < 4) return null;
        return self.extra[at..][0..4];
    }

    /// The owned slot which consumes a call result in its initializer.
    /// Only call this after ordinary operand and local references are valid.
    pub fn callInitializationSlot(self: *const Mir, id: InstId) ?LocalId {
        const transfer = self.insts.items(.data)[id.index()].call.initializes;
        if (transfer == .none or transfer.index() >= self.insts.len or
            self.tagOf(transfer) != .move_value) return null;
        const move = self.binaryOf(transfer);
        const ty = self.typeOf(id);
        if (move.rhs != id or self.typeOf(transfer) != ty or
            self.tagOf(move.lhs) != .addr_of or self.typeOf(move.lhs) != ty) return null;
        const slot = self.localOf(move.lhs);
        if (slot.index() < self.param_count or self.slotRoleOf(slot) != .value or
            self.locals[slot.index()] != ty) return null;
        return slot;
    }

    pub fn functionOf(self: *const Mir, i: InstId) FunctionId {
        self.expectPayload(i, .function);
        return self.insts.items(.data)[i.index()].function;
    }

    pub fn indirectCallOf(self: *const Mir, i: InstId) struct { callee: InstId, args: []const InstId } {
        self.expectPayload(i, .indirect_call);
        const call = self.insts.items(.data)[i.index()].indirect_call;
        const at = call.args.index();
        const n = self.extra[at].index();
        return .{ .callee = call.callee, .args = self.extra[at + 1 ..][0..n] };
    }

    pub fn indirectCallDataInRange(self: *const Mir, i: InstId) bool {
        self.expectPayload(i, .indirect_call);
        const at = self.insts.items(.data)[i.index()].indirect_call.args.index();
        if (at >= self.extra.len) return false;
        const n = self.extra[at].index();
        return n <= self.extra.len - at - 1;
    }

    /// Every position this function names a type at. See `NamedTypes`.
    pub fn namedTypes(self: *const Mir) NamedTypes {
        return .{ .f = self };
    }

    pub fn blockCount(self: *const Mir) u32 {
        return @intCast(self.blocks.len);
    }

    pub fn instsOf(self: *const Mir, b: BlockId) []const InstId {
        const blk = self.blocks[b.index()];
        return self.block_insts[blk.start..blk.end];
    }

    pub fn terminatorOf(self: *const Mir, b: BlockId) InstId {
        return self.blocks[b.index()].terminator;
    }

    pub fn tagOf(self: *const Mir, i: InstId) Inst.Tag {
        return self.insts.items(.tag)[i.index()];
    }

    pub fn typeOf(self: *const Mir, i: InstId) TypeId {
        return self.insts.items(.ty)[i.index()];
    }

    pub fn storageOf(self: *const Mir, i: InstId) types_mod.StorageType {
        return .{ .ty = self.typeOf(i), .array = self.insts.items(.array_storage)[i.index()] };
    }

    /// The layout used by a checked aggregate transfer. Verification requires
    /// both columnar operands to agree with its logical type and layout.
    pub fn transferStorageOf(self: *const Mir, i: InstId) types_mod.StorageType {
        const pair = self.binaryOf(i);
        return .{ .ty = self.typeOf(i), .array = self.storageOf(pair.lhs).array };
    }

    pub fn slotStorageOf(self: *const Mir, local: LocalId) types_mod.StorageType {
        return .{ .ty = self.locals[local.index()], .array = self.slot_arrays[local.index()] };
    }

    pub fn returnStorage(self: *const Mir) types_mod.StorageType {
        return .{ .ty = self.return_type, .array = self.return_array };
    }

    /// Whether a signature alone describes this body's physical boundary.
    /// Local storage beyond the formal parameters never enters the ABI.
    pub fn hasOrdinaryCallableLayout(self: *const Mir) bool {
        if (self.return_array != .ordinary) return false;
        for (self.slot_arrays[0..self.param_count]) |mode| {
            if (mode != .ordinary) return false;
        }
        return true;
    }

    pub fn resultRoleOf(self: *const Mir, i: InstId) ResultRole {
        return self.insts.items(.result_role)[i.index()];
    }

    pub fn slotRoleOf(self: *const Mir, local: LocalId) SlotRole {
        return self.slot_roles[local.index()];
    }

    pub fn spanOf(self: *const Mir, i: InstId) Span {
        return self.insts.items(.span)[i.index()];
    }

    pub fn constantOf(self: *const Mir, i: InstId) i128 {
        self.expectPayload(i, .constant);
        return self.insts.items(.data)[i.index()].constant;
    }

    /// The value of a float constant. The payload holds one integer whatever
    /// the type; for either float type it is the bits of the value as a
    /// double, which holds every `Float32` value exactly.
    pub fn floatConstantOf(self: *const Mir, i: InstId) f64 {
        self.expectPayload(i, .constant);
        const bits: u64 = @intCast(self.insts.items(.data)[i.index()].constant);
        return @bitCast(bits);
    }

    /// Which blob of the module's pool a `bytes_addr` names.
    pub fn bytesOf(self: *const Mir, i: InstId) u32 {
        self.expectPayload(i, .bytes);
        return self.insts.items(.data)[i.index()].bytes;
    }

    /// Which part of its span's position a `source_site` produces.
    pub fn siteOf(self: *const Mir, i: InstId) Inst.SitePart {
        self.expectPayload(i, .site);
        return self.insts.items(.data)[i.index()].site;
    }

    /// Which entry of the module's `statics` a `static_addr` names.
    pub fn staticOf(self: *const Mir, i: InstId) u32 {
        self.expectPayload(i, .static);
        return self.insts.items(.data)[i.index()].static;
    }

    test staticOf {
        var b = Mir.Builder.init(testing.allocator);
        defer b.deinit();
        const entry = try b.addBlock();
        const at = try b.addInst(entry, .{ .tag = .static_addr, .result_role = .managed_address, .ty = .u8, .span = Span.empty, .data = .{ .static = 2 } });
        _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = at } });
        var mir = try b.finish(entry, .from(0));
        defer mir.deinit(testing.allocator);
        try testing.expectEqual(@as(u32, 2), mir.staticOf(at));
    }

    pub fn localOf(self: *const Mir, i: InstId) LocalId {
        self.expectPayload(i, .local);
        return self.insts.items(.data)[i.index()].local;
    }

    pub fn storeOf(self: *const Mir, i: InstId) struct { local: LocalId, value: InstId } {
        self.expectPayload(i, .store);
        const d = self.insts.items(.data)[i.index()].store;
        return .{ .local = d.local, .value = d.value };
    }

    pub fn unaryOf(self: *const Mir, i: InstId) InstId {
        self.expectPayload(i, .unary);
        return self.insts.items(.data)[i.index()].unary;
    }

    /// The two operands of a binary instruction, and a field address's base
    /// and offset as its `lhs` and `rhs`.
    pub fn binaryOf(self: *const Mir, i: InstId) struct { lhs: InstId, rhs: InstId } {
        if (self.tagOf(i) == .field_addr) {
            const f = self.fieldAddrOf(i);
            return .{ .lhs = f.base, .rhs = f.offset };
        }
        self.expectPayload(i, .binary);
        const d = self.insts.items(.data)[i.index()].binary;
        return .{ .lhs = d.lhs, .rhs = d.rhs };
    }

    pub fn transferReasonOf(self: *const Mir, i: InstId) Inst.TransferReason {
        return switch (self.tagOf(i)) {
            .copy_value, .move_value => self.insts.items(.data)[i.index()].binary.transfer_reason,
            else => .unspecified,
        };
    }

    pub fn fieldAddrOf(self: *const Mir, i: InstId) Inst.FieldAddr {
        self.expectPayload(i, .field);
        return self.insts.items(.data)[i.index()].field;
    }

    pub fn floatMathOf(self: *const Mir, i: InstId) Inst.FloatMath {
        self.expectPayload(i, .float_math);
        return self.insts.items(.data)[i.index()].float_math;
    }

    pub fn rawAccessOf(self: *const Mir, i: InstId) Inst.RawAccess {
        self.expectPayload(i, .raw_access);
        const at = self.insts.items(.data)[i.index()].raw_access.index();
        const fields = self.extra[at..][0..Inst.RawAccess.extra_len];
        return .{
            .address = fields[0],
            .length = fields[1],
            .value = fields[2],
            .overflow_check = fields[3],
            .bounds_check = fields[4],
            .alignment_check = fields[5],
        };
    }

    /// Instruction references in a verified payload. Caller storage holds the
    /// fixed references in operand order. Variadic arguments remain in MIR.
    pub fn operandRefs(self: *const Mir, id: InstId, scratch: *[6]InstId) struct { fixed: []const InstId, args: []const InstId = &.{} } {
        const len: usize = switch (self.tagOf(id).payload()) {
            .unary => ref: {
                scratch[0] = self.unaryOf(id);
                break :ref 1;
            },
            .binary, .field => pair: {
                const pair = self.binaryOf(id);
                scratch[0..2].* = .{ pair.lhs, pair.rhs };
                break :pair 2;
            },
            .float_math => pair: {
                const math = self.floatMathOf(id);
                scratch[0..2].* = .{ math.lhs, math.rhs };
                break :pair 2;
            },
            .subspan => refs: {
                const subspan = self.subspanOf(id);
                scratch[0..4].* = .{ subspan.destination, subspan.source, subspan.start, subspan.count };
                break :refs 4;
            },
            .columnar_split => refs: {
                const split = self.columnarSplitOf(id);
                scratch[0..4].* = .{ split.owner, split.index, split.left, split.right };
                break :refs 4;
            },
            .column_projection => refs: {
                const column = self.columnProjectionOf(id);
                scratch[0..2].* = .{ column.destination, column.owner };
                break :refs 2;
            },
            .column_transfer => refs: {
                const field = self.columnTransferOf(id);
                scratch[0..4].* = .{ field.collection, field.row, field.bounds, field.value };
                break :refs if (self.tagOf(id) == .columnar_field_addr) 3 else 4;
            },
            .store => ref: {
                scratch[0] = self.storeOf(id).value;
                break :ref 1;
            },
            .check => ref: {
                scratch[0] = self.checkOf(id).value;
                break :ref 1;
            },
            .branch => ref: {
                scratch[0] = self.branchOf(id).cond;
                break :ref 1;
            },
            .trap => refs: {
                const trap = self.trapOf(id);
                scratch[0..2].* = .{ trap.message, trap.location };
                break :refs 2;
            },
            .raw_access => refs: {
                const raw = self.rawAccessOf(id);
                scratch.* = .{ raw.address, raw.length, raw.value, raw.overflow_check, raw.bounds_check, raw.alignment_check };
                break :refs scratch.len;
            },
            .call => return .{ .fixed = &.{}, .args = self.callOf(id).args },
            .indirect_call => {
                const call = self.indirectCallOf(id);
                scratch[0] = call.callee;
                return .{ .fixed = scratch[0..1], .args = call.args };
            },
            .constant, .bytes, .site, .static, .local, .function, .target => 0,
        };
        return .{ .fixed = scratch[0..len] };
    }

    pub const RawAddress = struct {
        base: InstId,
        byte_offset: InstId,
        byte_extent: InstId,
    };

    /// Decode the address described by a raw access. Verification separately
    /// establishes the order, storage provenance and exact checking predicates.
    pub fn rawAddressOf(self: *const Mir, raw: Inst.RawAccess) ?RawAddress {
        if (raw.address.index() >= self.insts.len or raw.length.index() >= self.insts.len) return null;
        if (self.tagOf(raw.address) != .add or self.typeOf(raw.address) != .u64 or self.typeOf(raw.length) != .u64) return null;
        const operands = self.binaryOf(raw.address);
        if (operands.lhs.index() >= self.insts.len or operands.rhs.index() >= self.insts.len) return null;
        if (self.typeOf(operands.lhs) != .u64 or self.typeOf(operands.rhs) != .u64) return null;
        return .{ .base = operands.lhs, .byte_offset = operands.rhs, .byte_extent = raw.length };
    }

    pub fn rawAccessDataInRange(self: *const Mir, i: InstId) bool {
        self.expectPayload(i, .raw_access);
        const at = self.insts.items(.data)[i.index()].raw_access.index();
        return at <= self.extra.len and self.extra.len - at >= Inst.RawAccess.extra_len;
    }

    pub fn checkOf(self: *const Mir, i: InstId) Inst.Check {
        self.expectPayload(i, .check);
        return self.insts.items(.data)[i.index()].check;
    }

    pub fn targetOf(self: *const Mir, i: InstId) BlockId {
        self.expectPayload(i, .target);
        return self.insts.items(.data)[i.index()].target;
    }

    pub fn branchOf(self: *const Mir, i: InstId) struct { cond: InstId, then_block: BlockId, else_block: BlockId } {
        self.expectPayload(i, .branch);
        const d = self.insts.items(.data)[i.index()].branch;
        return .{ .cond = d.cond, .then_block = d.then_block, .else_block = d.else_block };
    }

    pub fn trapOf(self: *const Mir, i: InstId) Inst.Trap {
        self.expectPayload(i, .trap);
        return self.insts.items(.data)[i.index()].trap;
    }

    /// The blocks a terminator hands control to: none, one, or two.
    ///
    /// Every walk that follows edges reads this rather than keeping a copy of
    /// what each tag means -- two walks holding a copy each is how a terminator
    /// added later reaches one of them and not the other. Exhaustive over every
    /// tag, so the addition is a compile error here before it is a wrong walk
    /// anywhere.
    pub fn successorsOf(self: *const Mir, t: InstId) [2]?BlockId {
        return switch (self.tagOf(t)) {
            .jump => .{ self.targetOf(t), null },
            .branch => blk: {
                const b = self.branchOf(t);
                break :blk .{ b.then_block, b.else_block };
            },
            .call_noreturn, .call_indirect_noreturn, .ret, .trap => .{ null, null },
            // Not terminators; a walk asking about one is a defect.
            .constant,
            .bytes_addr,
            .source_site,
            .static_addr,
            .address_bits,
            .benchmark_barrier,
            .load,
            .store,
            .addr_of,
            .borrow,
            .observe,
            .load_indirect,
            .store_indirect,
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
            .field_addr,
            .copy_value,
            .move_value,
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
            .call,
            .function_addr,
            .foreign_function_addr,
            .call_indirect,
            => |tag| std.debug.panic("compiler defect: {s} is not a terminator", .{@tagName(tag)}),
        };
    }

    /// Accumulates blocks and instructions while lowering. Blocks are filled
    /// out of order, because a check splits the block it is in, so each keeps
    /// its own list until the whole function is flattened.
    pub const Builder = struct {
        gpa: std.mem.Allocator,
        insts: InstList = .empty,
        loop_requests: std.ArrayList(LoopRequest) = .empty,
        loop_calls: std.ArrayList(LoopCall) = .empty,
        index_loops: std.ArrayList(IndexLoop) = .empty,
        block_index_loops: std.ArrayList(IndexLoopId) = .empty,
        current_index_loop: IndexLoopId = .none,
        /// Which block holds each instruction, parallel to `insts`, and
        /// `no_block` for a terminator, which a block names rather than holds.
        ///
        /// A vector per block recorded the same thing and cost a second append
        /// for every instruction built -- an index into it, then a capacity
        /// check and a store in the vector it found. A body of any size is
        /// millions of instructions and tens of blocks, so what was paid per
        /// instruction was paid to describe something there is almost none of.
        /// The order within a block is the order they were built in, which is
        /// the order they sit here.
        block_of: std.ArrayList(u32) = .empty,
        terminators: std.ArrayList(InstId) = .empty,
        extra: std.ArrayList(InstId) = .empty,
        call_sites: std.ArrayList(Mir.CallSite) = .empty,
        param_count: u32 = 0,
        return_type: TypeId = .unit,
        return_array: types_mod.ArrayStorage = .ordinary,
        signature: TypeId = .poison,
        locals: std.ArrayList(TypeId) = .empty,
        slot_roles: std.ArrayList(SlotRole) = .empty,
        slot_arrays: std.ArrayList(types_mod.ArrayStorage) = .empty,
        /// While set, every instruction built takes this span. A body spliced in
        /// from another declaration may come from another file, and a function
        /// holds one file, so its instructions carry the site that spliced it.
        located_at: ?Span = null,
        /// Authored file for newly emitted instructions; span relocation keeps
        /// its existing independent behavior. No row is allocated by default.
        source_file_override: ?FileId = null,
        instruction_sources: std.ArrayList(InstructionSource) = .empty,

        pub fn init(gpa: std.mem.Allocator) Builder {
            return .{ .gpa = gpa };
        }

        pub fn deinit(self: *Builder) void {
            self.instruction_sources.deinit(self.gpa);
            self.loop_requests.deinit(self.gpa);
            self.loop_calls.deinit(self.gpa);
            self.index_loops.deinit(self.gpa);
            self.block_index_loops.deinit(self.gpa);
            self.insts.deinit(self.gpa);
            self.block_of.deinit(self.gpa);
            self.terminators.deinit(self.gpa);
            self.extra.deinit(self.gpa);
            self.call_sites.deinit(self.gpa);
            self.locals.deinit(self.gpa);
            self.slot_roles.deinit(self.gpa);
            self.slot_arrays.deinit(self.gpa);
            self.* = undefined;
        }

        /// A block is its terminator's slot: one per block, appended here and
        /// filled by `setTerminator`, so the count of them is the count of
        /// blocks.
        pub fn addBlock(self: *Builder) !BlockId {
            const i: u32 = @intCast(self.terminators.items.len);
            try self.terminators.append(self.gpa, .none);
            errdefer _ = self.terminators.pop();
            if (self.block_index_loops.items.len != 0)
                try self.block_index_loops.append(self.gpa, self.current_index_loop);
            return BlockId.at(i);
        }

        pub fn beginIndexLoop(self: *Builder, loop: IndexLoop) !IndexLoopId {
            std.debug.assert(loop.parent == self.current_index_loop);
            if (self.block_index_loops.items.len == 0) {
                try self.block_index_loops.resize(self.gpa, self.terminators.items.len);
                @memset(self.block_index_loops.items, .none);
            }
            const id = IndexLoopId.at(@intCast(self.index_loops.items.len));
            try self.index_loops.append(self.gpa, loop);
            self.block_index_loops.items[loop.body.index()] = id;
            self.current_index_loop = id;
            return id;
        }

        pub fn endIndexLoop(self: *Builder, id: IndexLoopId, step: InstId) void {
            std.debug.assert(self.current_index_loop == id);
            const loop = &self.index_loops.items[id.index()];
            loop.step = step;
            loop.past_last = @intCast(self.index_loops.items.len);
            self.current_index_loop = loop.parent;
        }

        pub fn addLocal(self: *Builder, ty: TypeId, role: SlotRole) !LocalId {
            return self.addStorageLocal(.{ .ty = ty, .array = .ordinary }, role);
        }

        pub fn addStorageLocal(self: *Builder, storage: types_mod.StorageType, role: SlotRole) !LocalId {
            const i: u32 = @intCast(self.locals.items.len);
            try self.locals.append(self.gpa, storage.ty);
            errdefer _ = self.locals.pop();
            try self.slot_roles.append(self.gpa, role);
            errdefer _ = self.slot_roles.pop();
            try self.slot_arrays.append(self.gpa, storage.array);
            return LocalId.at(i);
        }

        pub fn slotRoleOf(self: *const Builder, local: LocalId) SlotRole {
            return self.slot_roles.items[local.index()];
        }

        pub fn addInst(self: *Builder, b: BlockId, inst: Inst) !InstId {
            std.debug.assert(!inst.tag.isTerminator());
            var recorded = inst;
            recorded.result_role = switch (inst.tag) {
                .store, .store_indirect, .store_raw, .copy_value, .move_value, .benchmark_barrier, .columnar_vec_range, .columnar_subspan, .columnar_split, .columnar_slice, .columnar_view, .columnar_read, .columnar_write => .none,
                else => inst.result_role,
            };
            return self.push(recorded, b.index());
        }

        pub fn setTerminator(self: *Builder, b: BlockId, inst: Inst) !InstId {
            std.debug.assert(inst.tag.isTerminator());
            var recorded = inst;
            recorded.result_role = .none;
            const id = try self.push(recorded, no_block);
            self.terminators.items[b.index()] = id;
            return id;
        }

        /// A call, with its arguments held out of line. The count comes first
        /// so a reader of the side array knows how far the run goes.
        pub fn addCall(
            self: *Builder,
            b: BlockId,
            role: ResultRole,
            ty: TypeId,
            span: Span,
            func: FunctionId,
            args: []const InstId,
        ) !InstId {
            const start: u32 = @intCast(self.extra.items.len);
            try self.extra.append(self.gpa, InstId.at(@intCast(args.len)));
            try self.extra.appendSlice(self.gpa, args);
            return self.addInst(b, .{
                .tag = .call,
                .result_role = role,
                .ty = ty,
                .span = span,
                .data = .{ .call = .{ .func = func, .args = ExtraIndex.at(start) } },
            });
        }

        /// Records that the written call `expr` lowered to the call instruction
        /// `call`.
        pub fn recordCallSite(self: *Builder, expr: node.ExprId, call: InstId) !void {
            try self.call_sites.append(self.gpa, .{ .expr = expr, .call = call });
        }

        pub fn addFunctionAddr(
            self: *Builder,
            b: BlockId,
            ty: TypeId,
            span: Span,
            function: FunctionId,
        ) !InstId {
            return self.addInst(b, .{
                .tag = .function_addr,
                .ty = ty,
                .span = span,
                .data = .{ .function = function },
            });
        }

        pub fn addForeignFunctionAddr(
            self: *Builder,
            b: BlockId,
            ty: TypeId,
            span: Span,
            function: FunctionId,
        ) !InstId {
            return self.addInst(b, .{
                .tag = .foreign_function_addr,
                .ty = ty,
                .span = span,
                .data = .{ .function = function },
            });
        }

        pub fn addIndirectCall(
            self: *Builder,
            b: BlockId,
            role: ResultRole,
            ty: TypeId,
            span: Span,
            callee: InstId,
            args: []const InstId,
        ) !InstId {
            const start: u32 = @intCast(self.extra.items.len);
            try self.extra.append(self.gpa, InstId.at(@intCast(args.len)));
            try self.extra.appendSlice(self.gpa, args);
            return self.addInst(b, .{
                .tag = .call_indirect,
                .result_role = role,
                .ty = ty,
                .span = span,
                .data = .{ .indirect_call = .{ .callee = callee, .args = ExtraIndex.at(start) } },
            });
        }

        pub fn setCallNoreturn(
            self: *Builder,
            b: BlockId,
            span: Span,
            func: FunctionId,
            args: []const InstId,
        ) !InstId {
            const start: u32 = @intCast(self.extra.items.len);
            try self.extra.append(self.gpa, InstId.at(@intCast(args.len)));
            try self.extra.appendSlice(self.gpa, args);
            return self.setTerminator(b, .{
                .tag = .call_noreturn,
                .ty = .unit,
                .span = span,
                .data = .{ .call = .{ .func = func, .args = ExtraIndex.at(start) } },
            });
        }

        pub fn setIndirectCallNoreturn(
            self: *Builder,
            b: BlockId,
            span: Span,
            callee: InstId,
            args: []const InstId,
        ) !InstId {
            const start: u32 = @intCast(self.extra.items.len);
            try self.extra.append(self.gpa, InstId.at(@intCast(args.len)));
            try self.extra.appendSlice(self.gpa, args);
            return self.setTerminator(b, .{
                .tag = .call_indirect_noreturn,
                .ty = .unit,
                .span = span,
                .data = .{ .indirect_call = .{ .callee = callee, .args = ExtraIndex.at(start) } },
            });
        }

        pub fn addColumnTransfer(
            self: *Builder,
            b: BlockId,
            tag: Inst.Tag,
            ty: TypeId,
            span: Span,
            transfer: Inst.ColumnTransfer,
        ) !InstId {
            std.debug.assert(tag.payload() == .column_transfer);
            const start = self.extra.items.len;
            try self.extra.appendSlice(self.gpa, &.{ transfer.collection, transfer.row, transfer.bounds, transfer.value });
            errdefer self.extra.shrinkRetainingCapacity(start);
            return self.addInst(b, .{
                .tag = tag,
                .result_role = if (tag == .columnar_field_addr) .managed_address else .none,
                .ty = ty,
                .span = span,
                .data = .{ .column_transfer = .{
                    .operands = .at(@intCast(start)),
                    .part = if (transfer.ordinal) |ordinal| .at(ordinal) else .none,
                } },
            });
        }

        pub fn addRawAccess(
            self: *Builder,
            b: BlockId,
            tag: Inst.Tag,
            ty: TypeId,
            span: Span,
            raw: Inst.RawAccess,
        ) !InstId {
            std.debug.assert(tag == .load_raw or tag == .store_raw or tag == .storage_addr);
            const start: u32 = @intCast(self.extra.items.len);
            try self.extra.appendSlice(self.gpa, &.{
                raw.address,
                raw.length,
                raw.value,
                raw.overflow_check,
                raw.bounds_check,
                raw.alignment_check,
            });
            return self.addInst(b, .{
                .tag = tag,
                .result_role = if (tag == .storage_addr) .managed_address else .value,
                .ty = ty,
                .span = span,
                .data = .{ .raw_access = ExtraIndex.at(start) },
            });
        }

        pub fn hasTerminator(self: *const Builder, b: BlockId) bool {
            return self.terminators.items[b.index()] != InstId.none;
        }

        /// What no block holds. A terminator is named by its block rather
        /// than listed in it, so it takes a slot here and no place in a run.
        const no_block = std.math.maxInt(u32);

        fn push(self: *Builder, inst: Inst, block: u32) !InstId {
            const i: u32 = @intCast(self.insts.len);
            var located = inst;
            if (self.located_at) |span| located.span = span;
            try self.insts.append(self.gpa, located);
            try self.block_of.append(self.gpa, block);
            const instruction = InstId.at(i);
            if (self.source_file_override) |file|
                try self.instruction_sources.append(self.gpa, .{ .instruction = instruction, .file = file });
            return instruction;
        }

        /// A block left without a terminator, which is a defect in whatever
        /// built the function rather than anything a program can provoke.
        pub const Unfinished = error{UnterminatedBlock};

        pub fn finish(self: *Builder, entry: BlockId, file: FileId) (Unfinished || std.mem.Allocator.Error)!Mir {
            const count = self.terminators.items.len;

            // Checked before anything is laid out, because this is where the
            // invariant is established: past this point a `Mir` is what every
            // reader assumes it is. `.none` copied through leaves the backend
            // indexing an instruction array at `0xFFFFFFFF`, and an assertion
            // would say so only in the builds that are not distributed.
            for (self.terminators.items) |t| {
                if (t == InstId.none) return error.UnterminatedBlock;
            }

            // Counted, then scattered. Each block's run is where its
            // instructions go, and walking `block_of` in order puts them in
            // the order they were built -- which is the order a block holds
            // them in, so nothing has to be sorted to say so.
            const starts = try self.gpa.alloc(u32, count + 1);
            defer self.gpa.free(starts);
            @memset(starts, 0);
            for (self.block_of.items) |b| {
                if (b != no_block) starts[b + 1] += 1;
            }
            for (1..count + 1) |i| starts[i] += starts[i - 1];

            const flat = try self.gpa.alloc(InstId, starts[count]);
            errdefer self.gpa.free(flat);

            const at = try self.gpa.alloc(u32, count);
            defer self.gpa.free(at);
            @memcpy(at, starts[0..count]);

            for (self.block_of.items, 0..) |b, i| {
                if (b == no_block) continue;
                flat[at[b]] = InstId.at(@intCast(i));
                at[b] += 1;
            }

            const blocks = try self.gpa.alloc(Block, count);
            errdefer self.gpa.free(blocks);
            for (0..count) |i| blocks[i] = .{
                .start = starts[i],
                .end = starts[i + 1],
                .terminator = self.terminators.items[i],
            };

            // One handover at a time, each owned from the moment it is taken.
            // Written as one struct literal, a field that fails leaves every
            // field before it already moved out of the builder and into
            // nothing: the builder no longer frees them and no `Mir` exists to.
            const extra = try self.extra.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(extra);

            var insts = self.insts.toOwnedSlice();
            errdefer insts.deinit(self.gpa);

            const block_insts = flat;

            const locals = try self.locals.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(locals);

            const slot_roles = try self.slot_roles.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(slot_roles);

            const slot_arrays = try self.slot_arrays.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(slot_arrays);

            const call_sites = try self.call_sites.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(call_sites);

            const index_loops = try self.index_loops.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(index_loops);
            const block_index_loops = try self.block_index_loops.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(block_index_loops);
            const loop_requests = try self.loop_requests.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(loop_requests);

            const loop_calls = try self.loop_calls.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(loop_calls);

            const instruction_sources = try self.instruction_sources.toOwnedSlice(self.gpa);
            errdefer self.gpa.free(instruction_sources);

            const done: Mir = .{
                .instruction_sources = instruction_sources,
                .loop_requests = loop_requests,
                .loop_calls = loop_calls,
                .index_loops = index_loops,
                .block_index_loops = block_index_loops,
                .file = file,
                .extra = extra,
                .param_count = self.param_count,
                .signature = self.signature,
                .slot_roles = slot_roles,
                .slot_arrays = slot_arrays,
                .return_type = self.return_type,
                .return_array = self.return_array,
                .insts = insts,
                .block_insts = block_insts,
                .blocks = blocks,
                .locals = locals,
                .entry = entry,
                .call_sites = call_sites,
            };

            // What flattening consumed rather than handed on. A builder is
            // released by the caller only where this fails, so a builder that
            // succeeded has to release the working lists itself -- everything
            // above is either given away or copied out by here.
            self.block_of.deinit(self.gpa);
            self.terminators.deinit(self.gpa);
            self.block_of = .empty;
            self.terminators = .empty;

            return done;
        }
    };
};

test "no instruction payload variant exceeds its widest scalar value" {
    inline for (@typeInfo(Inst.Data).@"union".fields) |field| {
        try testing.expect(@sizeOf(field.type) <= @sizeOf(i128));
    }
}

test "operand references cover every MIR payload in order" {
    var builder = Mir.Builder.init(testing.allocator);
    defer builder.deinit();
    const entry = try builder.addBlock();
    const a = try builder.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = .empty, .data = .{ .constant = 1 } });
    const b = try builder.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = .empty, .data = .{ .constant = 2 } });
    const slot = try builder.addLocal(.u64, .value);
    const Case = struct {
        id: InstId,
        fixed: []const InstId = &.{},
        args: []const InstId = &.{},
    };
    var cases: std.ArrayList(Case) = .empty;
    defer cases.deinit(testing.allocator);

    const fixed = [_]struct { tag: Inst.Tag, data: Inst.Data, refs: []const InstId = &.{} }{
        .{ .tag = .constant, .data = .{ .constant = 0 } },
        .{ .tag = .bytes_addr, .data = .{ .bytes = 1 } },
        .{ .tag = .source_site, .data = .{ .site = .line } },
        .{ .tag = .static_addr, .data = .{ .static = 1 } },
        .{ .tag = .load, .data = .{ .local = slot } },
        .{ .tag = .store, .data = .{ .store = .{ .local = slot, .value = b } }, .refs = &.{b} },
        .{ .tag = .observe, .data = .{ .unary = b }, .refs = &.{b} },
        .{ .tag = .add, .data = .{ .binary = .{ .lhs = b, .rhs = a } }, .refs = &.{ b, a } },
        .{ .tag = .field_addr, .data = .{ .field = .{ .base = a, .offset = b } }, .refs = &.{ a, b } },
        .{ .tag = .columnar_subspan, .data = .{ .subspan = .{ .destination = a, .source = b, .start = b, .count = a } }, .refs = &.{ a, b, b, a } },
        .{ .tag = .columnar_split, .data = .{ .columnar_split = .{ .owner = b, .index = a, .left = a, .right = b } }, .refs = &.{ b, a, a, b } },
        .{ .tag = .columnar_slice, .data = .{ .column_projection = .{ .destination = a, .owner = b, .ordinal = 1 } }, .refs = &.{ a, b } },
        .{ .tag = .float_math, .data = .{ .float_math = .{ .operation = .sqrt, .lhs = b } }, .refs = &.{ b, .none } },
        .{ .tag = .check, .data = .{ .check = .{ .value = a, .kind = .overflow } }, .refs = &.{a} },
        .{ .tag = .function_addr, .data = .{ .function = .at(1) } },
        .{ .tag = .jump, .data = .{ .target = entry } },
        .{ .tag = .branch, .data = .{ .branch = .{ .cond = a, .then_block = entry, .else_block = entry } }, .refs = &.{a} },
        .{ .tag = .trap, .data = .{ .trap = .{ .kind = .overflow, .location = b } }, .refs = &.{ .none, b } },
    };
    for (fixed) |case| {
        const inst: Inst = .{ .tag = case.tag, .ty = .u64, .span = .empty, .data = case.data };
        const id = if (case.tag.isTerminator())
            try builder.setTerminator(try builder.addBlock(), inst)
        else
            try builder.addInst(entry, inst);
        try cases.append(testing.allocator, .{ .id = id, .fixed = case.refs });
    }
    const field = try builder.addColumnTransfer(entry, .columnar_field_addr, .u8, .empty, .{ .collection = b, .row = a, .bounds = b, .value = .none, .ordinal = 1 });
    try cases.append(testing.allocator, .{ .id = field, .fixed = &.{ b, a, b } });
    const row = try builder.addColumnTransfer(entry, .columnar_read, .unit, .empty, .{ .collection = a, .row = b, .bounds = b, .value = a, .ordinal = null });
    try cases.append(testing.allocator, .{ .id = row, .fixed = &.{ a, b, b, a } });
    const raw = try builder.addRawAccess(entry, .load_raw, .u8, .empty, .{
        .address = a,
        .length = b,
        .overflow_check = b,
        .bounds_check = a,
    });
    try cases.append(testing.allocator, .{ .id = raw, .fixed = &.{ a, b, .none, b, a, .none } });
    const call = try builder.addCall(entry, .value, .u64, .empty, .at(0), &.{ b, a });
    try cases.append(testing.allocator, .{ .id = call, .args = &.{ b, a } });
    const indirect = try builder.addIndirectCall(entry, .value, .u64, .empty, raw, &.{ a, b });
    try cases.append(testing.allocator, .{ .id = indirect, .fixed = &.{raw}, .args = &.{ a, b } });
    _ = try builder.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = .empty, .data = .{ .unary = indirect } });
    var mir = try builder.finish(entry, .from(0));
    defer mir.deinit(testing.allocator);

    var covered: std.EnumSet(Inst.Payload) = .initEmpty();
    for (cases.items) |case| {
        var scratch: [6]InstId = undefined;
        const operands = mir.operandRefs(case.id, &scratch);
        try testing.expectEqualSlices(InstId, case.fixed, operands.fixed);
        try testing.expectEqualSlices(InstId, case.args, operands.args);
        if (case.fixed.len != 0) try testing.expect(&operands.fixed[0] == &scratch[0]);
        covered.insert(mir.tagOf(case.id).payload());
    }
    try testing.expectEqual(@typeInfo(Inst.Payload).@"enum".fields.len, covered.count());
}

test "a builder located at a site gives every instruction that site" {
    var b = Mir.Builder.init(testing.allocator);
    defer b.deinit();
    const entry = try b.addBlock();
    const own: Span = .{ .start = 40, .end = 44 };
    const site: Span = .{ .start = 3, .end = 9 };
    const before = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = own, .data = .{ .constant = 1 } });
    b.located_at = site;
    const inside = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = own, .data = .{ .constant = 2 } });
    const call = try b.addCall(entry, .value, .u8, own, FunctionId.at(0), &.{inside});
    b.located_at = null;
    const ret = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = own, .data = .{ .unary = call } });
    var m = try b.finish(entry, .from(0));
    defer m.deinit(testing.allocator);
    try testing.expectEqual(own, m.spanOf(before));
    try testing.expectEqual(site, m.spanOf(inside));
    try testing.expectEqual(site, m.spanOf(call));
    try testing.expectEqual(own, m.spanOf(ret));
}

test "result and slot roles survive builder finish" {
    var b = Mir.Builder.init(testing.allocator);
    defer b.deinit();

    const value_slot = try b.addLocal(.u8, .value);
    const address_slot = try b.addLocal(.u8, .managed_address);
    const entry = try b.addBlock();
    const value = try b.addInst(entry, .{
        .tag = .constant,
        .result_role = .value,
        .ty = .u8,
        .span = Span.empty,
        .data = .{ .constant = 1 },
    });
    const address = try b.addInst(entry, .{
        .tag = .addr_of,
        .result_role = .managed_address,
        .ty = .u8,
        .span = Span.empty,
        .data = .{ .local = value_slot },
    });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = value } });

    var mir = try b.finish(entry, .from(0));
    defer mir.deinit(testing.allocator);

    try testing.expectEqual(SlotRole.value, mir.slotRoleOf(value_slot));
    try testing.expectEqual(SlotRole.managed_address, mir.slotRoleOf(address_slot));
    try testing.expectEqual(ResultRole.value, mir.resultRoleOf(value));
    try testing.expectEqual(ResultRole.managed_address, mir.resultRoleOf(address));
    try testing.expectEqual(ResultRole.none, mir.resultRoleOf(mir.terminatorOf(entry)));
}

test "a built block reports its instructions and its terminator" {
    var b = Mir.Builder.init(testing.allocator);
    defer b.deinit();

    const blk = try b.addBlock();
    const c = try b.addInst(blk, .{
        .tag = .constant,
        .ty = .u8,
        .span = Span.empty,
        .data = .{ .constant = 7 },
    });
    _ = try b.setTerminator(blk, .{
        .tag = .ret,
        .ty = .unit,
        .span = Span.empty,
        .data = .{ .unary = c },
    });

    var mir = try b.finish(blk, .from(0));
    defer mir.deinit(testing.allocator);

    try testing.expectEqual(@as(usize, 1), mir.instsOf(blk).len);
    try testing.expectEqual(Inst.Tag.ret, mir.tagOf(mir.terminatorOf(blk)));
    try testing.expectEqual(@as(i128, 7), mir.constantOf(mir.instsOf(blk)[0]));
}

test "blocks keep their own instructions when filled out of order" {
    var b = Mir.Builder.init(testing.allocator);
    defer b.deinit();

    const first = try b.addBlock();
    const second = try b.addBlock();

    // Interleaved, as a check splitting a block produces.
    const a = try b.addInst(first, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 1 } });
    const c = try b.addInst(second, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 2 } });
    _ = try b.addInst(first, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 3 } });

    _ = try b.setTerminator(first, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = second } });
    _ = try b.setTerminator(second, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = c } });

    var mir = try b.finish(first, .from(0));
    defer mir.deinit(testing.allocator);

    try testing.expectEqual(@as(usize, 2), mir.instsOf(first).len);
    try testing.expectEqual(@as(usize, 1), mir.instsOf(second).len);
    try testing.expectEqual(a, mir.instsOf(first)[0]);
    try testing.expectEqual(second, mir.targetOf(mir.terminatorOf(first)));
}

test "a block without a terminator is visible as unfinished" {
    var b = Mir.Builder.init(testing.allocator);
    defer b.deinit();

    const blk = try b.addBlock();
    try testing.expect(!b.hasTerminator(blk));
    _ = try b.setTerminator(blk, .{ .tag = .trap, .ty = .unit, .span = Span.empty, .data = .{ .trap = .{ .kind = .overflow } } });
    try testing.expect(b.hasTerminator(blk));
}

test "locals carry their type" {
    var b = Mir.Builder.init(testing.allocator);
    defer b.deinit();

    const x = try b.addLocal(.u8, .value);
    const y = try b.addLocal(.i64, .value);
    const blk = try b.addBlock();
    _ = try b.setTerminator(blk, .{ .tag = .trap, .ty = .unit, .span = Span.empty, .data = .{ .trap = .{ .kind = .overflow } } });

    var mir = try b.finish(blk, .from(0));
    defer mir.deinit(testing.allocator);

    try testing.expectEqual(TypeId.u8, mir.locals[x.index()]);
    try testing.expectEqual(TypeId.i64, mir.locals[y.index()]);
}

test "a block left without a terminator does not become a function" {
    var b = Mir.Builder.init(testing.allocator);
    defer b.deinit();

    const entry = try b.addBlock();
    const stranded = try b.addBlock();
    _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = stranded } });

    try testing.expectError(error.UnterminatedBlock, b.finish(entry, .from(0)));
}

test "storage types decide slot extent and alignment" {
    var arena = std.heap.ArenaAllocator.init(testing.allocator);
    defer arena.deinit();
    const gpa = arena.allocator();

    var b = Mir.Builder.init(gpa);
    defer b.deinit();
    const entry = try b.addBlock();
    const byte = try b.addLocal(.u8, .value);
    const half = try b.addLocal(.u16, .value);
    const boolean = try b.addLocal(.bool_, .value);
    const float = try b.addLocal(.f64, .value);
    const address = try b.addLocal(.u16, .managed_address);
    const unit = try b.addLocal(.unit, .value);
    const aggregate_ty = TypeId.at(@intCast(TypeId.builtins.len));
    const enum_ty = TypeId.at(@intCast(TypeId.builtins.len + 1));
    const aggregate = try b.addLocal(aggregate_ty, .value);
    const enum_tag = try b.addLocal(enum_ty, .value);
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .unit, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = zero } });

    const mir = try b.finish(entry, .from(0));
    const count = TypeId.builtins.len + 2;
    var representations = try TypeRepresentations.of(gpa, count, .{ .computation = .invalid, .storage = .invalid });
    representations.set(.u8, .{ .computation = .{ .integer = .unsigned }, .storage = .{ .integer = .{ .signedness = .unsigned, .bits = 8 } } });
    representations.set(.u16, .{ .computation = .{ .integer = .unsigned }, .storage = .{ .integer = .{ .signedness = .unsigned, .bits = 16 } } });
    representations.set(.bool_, .{ .computation = .boolean, .storage = .boolean });
    representations.set(.f64, .{ .computation = .{ .float = 64 }, .storage = .{ .float = 64 } });
    representations.set(.unit, .{ .computation = .unit, .storage = .unit });
    representations.set(aggregate_ty, .{ .computation = .indirect, .storage = .bytes });
    representations.set(enum_ty, .{ .computation = .enum_tag, .storage = .enum_tag });
    const layouts = try gpa.alloc(Layout, count);
    @memset(layouts, Layout.scalar);
    layouts[aggregate_ty.index()] = .{ .size = 24, .alignment = 8, .indirect = true };

    const module: Module = .{
        .functions = try gpa.dupe(Mir, &.{mir}),
        .external = &.{false},
        .bytes = &.{},
        .names = &.{},
        .origins = &.{},
        .representations = representations,
        .layouts = layouts,
        .entry = .at(0),
    };
    const f = &module.functions[0];

    try testing.expectEqual(@as(u32, 1), module.slotExtentOf(f, byte));
    try testing.expectEqual(@as(u32, 1), module.slotAlignmentOf(f, byte));
    try testing.expectEqual(@as(u32, 2), module.slotExtentOf(f, half));
    try testing.expectEqual(@as(u32, 2), module.slotAlignmentOf(f, half));
    try testing.expectEqual(@as(u32, 1), module.slotExtentOf(f, boolean));
    try testing.expectEqual(@as(u32, 1), module.slotAlignmentOf(f, boolean));
    try testing.expectEqual(@as(u32, 8), module.slotExtentOf(f, float));
    try testing.expectEqual(@as(u32, 8), module.slotAlignmentOf(f, float));
    try testing.expectEqual(@as(u32, Layout.word), module.slotExtentOf(f, address));
    try testing.expectEqual(@as(u32, Layout.word), module.slotAlignmentOf(f, address));
    try testing.expectEqual(@as(u32, Layout.word), module.slotExtentOf(f, unit));
    try testing.expectEqual(@as(u32, Layout.word), module.slotAlignmentOf(f, unit));
    try testing.expectEqual(@as(u32, 24), module.slotExtentOf(f, aggregate));
    try testing.expectEqual(@as(u32, 8), module.slotAlignmentOf(f, aggregate));
    try testing.expectEqual(@as(u32, 8), module.slotExtentOf(f, enum_tag));
    try testing.expectEqual(@as(u32, 8), module.slotAlignmentOf(f, enum_tag));
}

test "a module frees what it owns, and a hand-built one owns the same things" {
    const gpa = testing.allocator;

    var b = Mir.Builder.init(gpa);
    defer b.deinit();
    const entry = try b.addBlock();
    const v = try b.addInst(entry, .{ .tag = .constant, .ty = .u8, .span = Span.empty, .data = .{ .constant = 0 } });
    _ = try b.setTerminator(entry, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = v } });

    // What lowering hands over, built by hand: the symbol is the module's and
    // so is the layout table. A constructor that lent either a static instead
    // would have `deinit` free storage it does not own, which is a fault the
    // allocator behind this test reports and an arena hides.
    const functions = try gpa.alloc(Mir, 1);
    functions[0] = try b.finish(entry, .from(0));
    const names = try gpa.alloc([]const u8, 1);
    names[0] = try gpa.dupe(u8, "main");

    const statics = try gpa.alloc(Static, 1);
    statics[0] = .{ .ty = .u8, .parts = try gpa.dupe(StaticPart, &.{.{ .offset = 0, .ty = .u8, .value = .{ .constant = 7 } }}) };

    var module: Module = .{
        .functions = functions,
        .bytes = &.{},
        .statics = statics,
        .external = try gpa.dupe(bool, &.{false}),
        .names = names,
        .origins = &.{},
        .layouts = try gpa.dupe(Layout, &.{Layout.scalar}),
        .entry = FunctionId.at(0),
    };
    module.deinit(gpa);
}

comptime {
    _ = Mir;
}

test "ordinary loop calls and requested edges survive builder allocation failures" {
    const Case = struct {
        fn run(gpa: std.mem.Allocator) !void {
            for ([_]bool{ false, true }) |requested| {
                var b = Mir.Builder.init(gpa);
                defer b.deinit();
                const entry = try b.addBlock();
                const header = try b.addBlock();
                _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = header } });
                _ = try b.setTerminator(header, .{ .tag = .jump, .ty = .unit, .span = Span.empty, .data = .{ .target = header } });
                if (requested) try b.loop_requests.append(gpa, .{ .header = header, .latch = header });
                const call = try b.addCall(header, .value, .u8, Span.empty, .at(0), &.{});
                try b.loop_calls.append(gpa, .{ .header = header, .latch = header, .call = call });
                var function = try b.finish(entry, .from(0));
                defer function.deinit(gpa);
                try testing.expectEqual(@as(usize, @intFromBool(requested)), function.loop_requests.len);
                if (requested) {
                    try testing.expectEqual(header, function.loop_requests[0].header);
                    try testing.expectEqual(header, function.loop_requests[0].latch);
                }
                try testing.expectEqual(@as(usize, 1), function.loop_calls.len);
                try testing.expectEqual(header, function.loop_calls[0].header);
                try testing.expectEqual(header, function.loop_calls[0].latch);
                try testing.expectEqual(call, function.loop_calls[0].call);
            }
        }
    };
    var counted = testing.FailingAllocator.init(testing.allocator, .{});
    try Case.run(counted.allocator());
    try testing.expect(counted.alloc_index > 10);
    try testing.expectEqual(counted.allocated_bytes, counted.freed_bytes);
    std.debug.print("ordinary loop calls builder failing-allocation positions={d}\n", .{counted.alloc_index});
    try testing.checkAllAllocationFailures(testing.allocator, Case.run, .{});
}

test "instruction source locations retain the authored file" {
    const gpa = testing.allocator;
    var builder = Mir.Builder.init(gpa);
    defer builder.deinit();
    const block = try builder.addBlock();
    const value = try builder.addInst(block, .{ .tag = .constant, .ty = .u8, .span = .{ .start = 2, .end = 3 }, .data = .{ .constant = 0 } });
    const exit = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = .{ .start = 4, .end = 5 }, .data = .{ .unary = value } });
    var function = try builder.finish(block, .from(0));
    defer function.deinit(gpa);
    function.instruction_sources = try gpa.dupe(Mir.InstructionSource, &.{.{ .instruction = value, .file = .from(1) }});
    try testing.expectEqualDeep(Loc{ .file = .from(1), .span = .{ .start = 2, .end = 3 } }, function.instructionLocation(value));
    try testing.expectEqualDeep(Loc{ .file = .from(0), .span = .{ .start = 4, .end = 5 } }, function.instructionLocation(exit));
}

test "instruction source builder owns sparse rows through every allocation failure" {
    const Case = struct {
        fn run(underlying: std.mem.Allocator) !void {
            // Exercise toOwnedSlice's allocating shrink path as well.
            var no_resize = testing.FailingAllocator.init(underlying, .{ .resize_fail_index = 0 });
            const gpa = no_resize.allocator();
            var builder = Mir.Builder.init(gpa);
            defer builder.deinit();
            const block = try builder.addBlock();
            const first = try builder.addInst(block, .{ .tag = .constant, .ty = .u8, .span = .{ .start = 1, .end = 2 }, .data = .{ .constant = 0 } });
            builder.source_file_override = .from(1);
            builder.located_at = .{ .start = 3, .end = 4 };
            const authored = try builder.addInst(block, .{ .tag = .constant, .ty = .u8, .span = .{ .start = 8, .end = 9 }, .data = .{ .constant = 1 } });
            builder.source_file_override = null;
            builder.located_at = null;
            _ = try builder.setTerminator(block, .{ .tag = .ret, .ty = .unit, .span = Span.empty, .data = .{ .unary = first } });
            var function = try builder.finish(block, .from(0));
            defer function.deinit(gpa);
            try testing.expectEqual(@as(usize, 1), function.instruction_sources.len);
            try testing.expectEqualDeep(Loc{ .file = .from(1), .span = .{ .start = 3, .end = 4 } }, function.instructionLocation(authored));
            try testing.expectEqualDeep(Loc{ .file = .from(0), .span = .{ .start = 1, .end = 2 } }, function.instructionLocation(first));
        }
    };
    try testing.checkAllAllocationFailures(testing.allocator, Case.run, .{});
}
