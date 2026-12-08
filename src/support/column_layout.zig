const std = @import("std");
const testing = std.testing;

pub const Column = struct {
    offset: u64,
    stride: u64,

    fn endAt(self: Column, count: u64, limit: u64) ?u64 {
        const bytes = std.math.mul(u64, self.stride, count) catch return null;
        const end = std.math.add(u64, self.offset, bytes) catch return null;
        return if (end <= limit) end else null;
    }

    /// Translate a checked live range into bytes, still bounded by the
    /// backing column's capacity and the available allocation extent.
    pub fn window(self: Column, capacity: u64, rows: RowRange, limit: u64) ?ByteWindow {
        if (rows.start > capacity or rows.count > capacity - rows.start) return null;
        _ = self.endAt(capacity, limit) orelse return null;
        // Both products and the addition fit because the entire column fits.
        return .{ .offset = self.offset + self.stride * rows.start, .size = self.stride * rows.count };
    }
};

pub const ByteWindow = struct {
    offset: u64,
    size: u64,
};

pub const Extent = struct {
    size: u64,
    alignment: u32,
};

/// A window in the backing owner's row coordinates. Its numeric bounds are
/// independent of the backing loan that authorizes access.
pub const RowRange = struct {
    start: u64,
    count: u64,

    pub fn fromLive(capacity: u64, live: u64, start: u64, count: u64) ?RowRange {
        if (live > capacity) return null;
        const whole: RowRange = .{ .start = 0, .count = live };
        return whole.narrow(start, count);
    }

    pub fn narrow(self: RowRange, start: u64, count: u64) ?RowRange {
        if (start > self.count or count > self.count - start) return null;
        const origin = std.math.add(u64, self.start, start) catch return null;
        if (count > std.math.maxInt(u64) - origin) return null;
        return .{ .start = origin, .count = count };
    }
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
        const column: Column = .{ .offset = offset, .stride = stride };
        const end = column.endAt(self.count, self.limit) orelse return null;
        self.end = end;
        self.alignment = @max(self.alignment, alignment);
        return column;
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

test "columnar row ranges retain live bounds when narrowed" {
    const rows = RowRange.fromLive(19, 11, 3, 7).?;
    try testing.expectEqual(RowRange{ .start = 7, .count = 3 }, rows.narrow(4, 3).?);
    try testing.expectEqual(RowRange{ .start = 10, .count = 0 }, rows.narrow(7, 0).?);
    try testing.expect(rows.narrow(4, 4) == null);
    try testing.expect(rows.narrow(8, 0) == null);
    try testing.expect(RowRange.fromLive(19, 11, 10, 2) == null);
    try testing.expect(RowRange.fromLive(19, 11, 12, 0) == null);
    try testing.expect(RowRange.fromLive(10, 11, 0, 0) == null);

    const limit = std.math.maxInt(u64);
    const tail = RowRange.fromLive(limit, limit, limit - 7, 7).?;
    try testing.expectEqual(RowRange{ .start = limit, .count = 0 }, tail.narrow(7, 0).?);
    try testing.expect(tail.narrow(7, 1) == null);
}

test "projecting a column separates the backing capacity from its live window" {
    const column: Column = .{ .offset = 24, .stride = 8 };
    const rows = RowRange.fromLive(19, 11, 3, 7).?;
    const inner = rows.narrow(4, 3).?;
    const backing = 24 + 19 * 8;
    try testing.expectEqual(ByteWindow{ .offset = 80, .size = 24 }, column.window(19, inner, backing).?);
    try testing.expect(column.window(19, inner, backing - 1) == null);
    try testing.expect(column.window(19, .{ .start = 18, .count = 2 }, backing) == null);
    try testing.expect(column.window(std.math.maxInt(u64), rows, std.math.maxInt(u64)) == null);

    const marker: Column = .{ .offset = 24, .stride = 0 };
    try testing.expectEqual(ByteWindow{ .offset = 24, .size = 0 }, marker.window(19, inner, 24).?);
    const empty = rows.narrow(7, 0).?;
    try testing.expectEqual(ByteWindow{ .offset = 104, .size = 0 }, column.window(19, empty, backing).?);
}
