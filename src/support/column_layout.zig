const std = @import("std");
const testing = std.testing;

pub const Column = struct {
    offset: u64,
    stride: u64,
};

pub const Extent = struct {
    size: u64,
    alignment: u32,
};

/// Place one column per field, in declaration order. The caller supplies the
/// target field layouts and the byte limit of the enclosing storage.
pub const Placement = struct {
    count: u64,
    limit: u64,
    end: u64 = 0,
    alignment: u32 = 1,

    pub fn append(self: *Placement, size: u32, alignment: u32) ?Column {
        const stride = alignUp(size, alignment) orelse return null;
        if (stride > self.limit) return null;
        const offset = alignUp(self.end, alignment) orelse return null;
        const bytes = std.math.mul(u64, stride, self.count) catch return null;
        const end = std.math.add(u64, offset, bytes) catch return null;
        if (end > self.limit) return null;
        self.end = end;
        self.alignment = @max(self.alignment, alignment);
        return .{ .offset = offset, .stride = stride };
    }

    pub fn extent(self: Placement) ?Extent {
        const size = alignUp(self.end, self.alignment) orelse return null;
        if (size > self.limit) return null;
        return .{ .size = size, .alignment = self.alignment };
    }
};

fn alignUp(offset: u64, alignment: u32) ?u64 {
    const remainder = offset % alignment;
    if (remainder == 0) return offset;
    return std.math.add(u64, offset, alignment - remainder) catch null;
}

test "column placement honors runtime capacity and aligned empty fields" {
    var placement: Placement = .{ .count = 3, .limit = std.math.maxInt(u64) };
    try testing.expectEqual(Column{ .offset = 0, .stride = 1 }, placement.append(1, 1).?);
    try testing.expectEqual(Column{ .offset = 8, .stride = 0 }, placement.append(0, 8).?);
    try testing.expectEqual(Column{ .offset = 8, .stride = 4 }, placement.append(4, 4).?);
    try testing.expectEqual(Extent{ .size = 24, .alignment = 8 }, placement.extent().?);

    var wide: Placement = .{ .count = @as(u64, 1) << 32, .limit = std.math.maxInt(u64) };
    try testing.expectEqual(Column{ .offset = 0, .stride = 1 }, wide.append(1, 1).?);
    try testing.expectEqual(Column{ .offset = @as(u64, 1) << 32, .stride = 0 }, wide.append(0, 8).?);
    try testing.expectEqual(Extent{ .size = @as(u64, 1) << 32, .alignment = 8 }, wide.extent().?);
}

test "column placement refuses overflowing extents without changing placed columns" {
    const maximum = std.math.maxInt(u64);
    var placement: Placement = .{ .count = maximum - 6, .limit = maximum };
    try testing.expect(placement.append(2, 2) == null);
    try testing.expectEqual(Extent{ .size = 0, .alignment = 1 }, placement.extent().?);
    _ = placement.append(1, 1).?;
    try testing.expect(placement.append(1, 1) == null);
    try testing.expect(placement.append(0, 8) == null);
    try testing.expectEqual(Extent{ .size = maximum - 6, .alignment = 1 }, placement.extent().?);

    var unpadded: Placement = .{ .count = maximum - 6, .limit = maximum };
    _ = unpadded.append(0, 8).?;
    _ = unpadded.append(1, 1).?;
    try testing.expect(unpadded.extent() == null);

    var bounded: Placement = .{ .count = 3, .limit = 15 };
    _ = bounded.append(4, 4).?;
    try testing.expect(bounded.append(1, 4) == null);
    try testing.expectEqual(Extent{ .size = 12, .alignment = 4 }, bounded.extent().?);
}
