//! Structured counted-loop text shared by numerical lowering strategies.
//! Counts are already proved by the MIR consumer; this module chooses no
//! source qualification, arithmetic semantics or hardware vector width.
const std = @import("std");
const InstId = @import("../mir/mir.zig").InstId;

pub const Counted = struct {
    id: InstId,
    count: u64,
    step: u32 = 1,

    pub fn begin(self: Counted, w: *std.Io.Writer) std.Io.Writer.Error!void {
        const n = self.id.index();
        try w.print(
            "    %loop{d}_zero = arith.constant 0 : index\n" ++
                "    %loop{d}_limit = arith.constant {d} : index\n" ++
                "    %loop{d}_step = arith.constant {d} : index\n" ++
                "    scf.for %loop{d}_index = %loop{d}_zero to %loop{d}_limit step %loop{d}_step {{\n",
            .{ n, n, self.count, n, self.step, n, n, n, n },
        );
    }

    pub fn index(self: Counted, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.print("%loop{d}_index", .{self.id.index()});
    }

    pub fn end(_: Counted, w: *std.Io.Writer) std.Io.Writer.Error!void {
        try w.writeAll("      scf.yield\n    }\n");
    }
};
