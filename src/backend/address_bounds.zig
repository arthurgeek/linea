//! Shared facts about immutable storage origins and checked address extents.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const TypeId = @import("../sema/types.zig").TypeId;

pub const StaticObject = struct {
    index: u32,
    ty: TypeId,
};

/// A direct, typed address of a module's read-only storage.
pub fn staticObject(module: *const mir.Module, f: *const mir.Mir, id: mir.InstId) ?StaticObject {
    if (f.tagOf(id) != .static_addr or f.resultRoleOf(id) != .managed_address) return null;
    const index = f.staticOf(id);
    if (index >= module.statics.len) return null;
    const ty = module.statics[index].ty;
    return if (f.typeOf(id) == ty) .{ .index = index, .ty = ty } else null;
}

/// Resolves a direct address of a value slot owned by this function.
pub fn privateValueSlot(f: *const mir.Mir, address: mir.InstId) ?mir.LocalId {
    if (f.tagOf(address) != .addr_of) return null;
    const slot = f.localOf(address);
    return if (slot.index() >= f.param_count and f.slotRoleOf(slot) == .value) slot else null;
}

/// Resolve inline fields of a private slot. A loaded address can point outside
/// its frame even when the field containing the address belongs to the frame.
pub fn privateProjectedValueSlot(f: *const mir.Mir, address: mir.InstId) ?mir.LocalId {
    var root = address;
    while (f.tagOf(root) == .field_addr) root = f.fieldAddrOf(root).base;
    return privateValueSlot(f, root);
}

/// The upper endpoint of a nonempty set of offsets covers every access
/// of the given width. For an empty access, a one-past-end address fits.
pub fn fitsByteInterval(maximum_offset: u64, access_size: u64, storage_size: u64) bool {
    return access_size <= storage_size and maximum_offset <= storage_size - access_size;
}

/// An unscaled UInt64 ordinal compared strictly with an upper extent,
/// which may be dynamic. The caller establishes where the check executes.
pub fn unsignedLessOperands(f: *const mir.Mir, id: mir.InstId) ?struct { lhs: mir.InstId, rhs: mir.InstId } {
    if (f.tagOf(id) != .cmp_lt or f.typeOf(id) != .bool_) return null;
    const comparison = f.binaryOf(id);
    if (f.typeOf(comparison.lhs) != .u64 or f.typeOf(comparison.rhs) != .u64) return null;
    return .{ .lhs = comparison.lhs, .rhs = comparison.rhs };
}

pub const UnsignedLimit = struct {
    operand: mir.InstId,
    exclusive: u64,

    /// Recognize an unsigned index comparison on the unscaled ordinal.
    pub fn fromComparison(f: *const mir.Mir, id: mir.InstId) ?UnsignedLimit {
        const comparison = unsignedLessOperands(f, id) orelse return null;
        if (f.tagOf(comparison.rhs) != .constant) return null;
        const bound = std.math.cast(u64, f.constantOf(comparison.rhs)) orelse return null;
        return .{ .operand = comparison.lhs, .exclusive = bound };
    }

    pub fn admits(self: UnsignedLimit, ordinal: mir.InstId, maximum: u64) bool {
        return self.operand == ordinal and maximum < self.exclusive;
    }
};

test "shared address extent comparison cannot overflow at one past storage" {
    const limit = std.math.maxInt(u64);
    try std.testing.expect(fitsByteInterval(limit - 4, 4, limit));
    try std.testing.expect(!fitsByteInterval(limit - 3, 4, limit));
    try std.testing.expect(fitsByteInterval(limit, 0, limit));
    try std.testing.expect(!fitsByteInterval(0, 4, 3));
    try std.testing.expect(!fitsByteInterval(1, 0, 0));
}

test "shared address unsigned limit proves only its own ordinal strictly below the bound" {
    const index = mir.InstId.at(0);
    const other = mir.InstId.at(1);
    const limit: UnsignedLimit = .{ .operand = index, .exclusive = 65 };
    try std.testing.expect(limit.admits(index, 64));
    try std.testing.expect(!limit.admits(index, 65));
    try std.testing.expect(!limit.admits(other, 0));
}
