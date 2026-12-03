//! Emit the specified 64-lane ordered fold and halving tree.
const std = @import("std");

pub const Form = enum { standalone, staged, staged_prefetch };

pub fn write(w: *std.Io.Writer, root: []const u8, form: Form) !void {
    const call = if (form == .standalone) "spirv.FunctionCall" else "func.call";
    const Field = enum { packet, prefetch, tail, tree, initial };
    var parts = std.mem.splitScalar(u8, @embedFile("reduce.mlir"), '$');
    try w.writeAll(parts.first());
    while (parts.next()) |field| {
        switch (std.meta.stringToEnum(Field, field).?) {
            .packet => if (form == .staged_prefetch)
                try w.writeAll("    %packet = spirv.Variable : !spirv.ptr<vector<4xi32>, Function>"),
            .prefetch => if (form == .staged_prefetch) try writePrefetch(w, call, root),
            .tail => try w.print("      %folded = {s} {s}(%old, %next) : (i32, i32) -> i32", .{ call, root }),
            .tree => try writeTree(w, call, root),
            .initial => try w.print("        %withinitial = {s} {s}(%initial, %tree) : (i32, i32) -> i32", .{ call, root }),
        }
        try w.writeAll(parts.next().?);
    }
}

fn writePrefetch(w: *std.Io.Writer, call: []const u8, root: []const u8) !void {
    // Compare against a clipped limit so the range check does not add to
    // a potentially large index. The buffer contract bounds n by the
    // device's UInt32 byte range divided by the element size.
    try w.writeAll(
        \\    %last_offset = spirv.Constant 192 : i32
        \\    %packet_stride = spirv.Constant 256 : i32
        \\    %enough = spirv.UGreaterThan %n, %last_offset : i32
        \\    %shortened = spirv.ISub %n, %last_offset : i32
        \\    %limit = spirv.Select %enough, %shortened, %z : i1, i32
        \\    spirv.mlir.loop {
        \\      spirv.Branch ^header
        \\    ^header:
        \\      %base = spirv.Load "Function" %position : i32
        \\      %whole = spirv.ULessThan %base, %limit : i32
        \\      spirv.BranchConditional %whole, ^body, ^done
        \\    ^body:
        \\
    );
    for (0..4) |i| try w.print(
        \\      %offset{d} = spirv.Constant {d} : i32
        \\      %index{d} = spirv.IAdd %base, %offset{d} : i32
        \\      %wordp{d} = spirv.AccessChain %in[%z, %index{d}] : !spirv.ptr<!spirv.struct<(!spirv.rtarray<i32, stride=4> [0])>, StorageBuffer>, i32, i32 -> !spirv.ptr<i32, StorageBuffer>
        \\      %word{d} = spirv.Load "StorageBuffer" %wordp{d} : i32
        \\
    , .{ i, i * 64, i, i, i, i, i, i });
    // Keep the four reads together across SPIR-V translation. Forwarding
    // each load into its dependent call loses memory-level parallelism.
    try w.writeAll(
        \\      %words = spirv.CompositeConstruct %word0, %word1, %word2, %word3 : (i32, i32, i32, i32) -> vector<4xi32>
        \\      spirv.Store "Function" %packet, %words : vector<4xi32>
        \\      %loaded = spirv.Load "Function" %packet : vector<4xi32>
        \\      %sum0 = spirv.Load "Function" %acc : i32
        \\
    );
    for (0..4) |i|
        try w.print("      %element{d} = spirv.CompositeExtract %loaded[{d} : i32] : vector<4xi32>\n", .{ i, i });
    for (0..4) |i|
        try w.print("      %sum{d} = {s} {s}(%sum{d}, %element{d}) : (i32, i32) -> i32\n", .{ i + 1, call, root, i, i });
    try w.writeAll(
        \\      spirv.Store "Function" %acc, %sum4 : i32
        \\      spirv.Branch ^continue
        \\    ^continue:
        \\      %next_base = spirv.IAdd %base, %packet_stride : i32
        \\      spirv.Store "Function" %position, %next_base : i32
        \\      spirv.Branch ^header
        \\    ^done:
        \\      spirv.mlir.merge
        \\    }
        \\
    );
}

fn writeTree(w: *std.Io.Writer, call: []const u8, root: []const u8) !void {
    // At width w, the minimum source lane in each right subtree is lane+w.
    // A nonempty right subtree implies its left sibling is also nonempty.
    for ([_]u32{ 32, 16, 8, 4, 2, 1 }) |width| try w.print(
        \\    %w{d} = spirv.Constant {d} : i32
        \\    %other{d} = spirv.IAdd %lane, %w{d} : i32
        \\    %active{d} = spirv.ULessThan %lane, %w{d} : i32
        \\    %present{d} = spirv.ULessThan %other{d}, %n : i32
        \\    %both{d} = spirv.LogicalAnd %active{d}, %present{d} : i1
        \\    spirv.mlir.selection {{
        \\      spirv.BranchConditional %both{d}, ^join, ^done
        \\    ^join:
        \\      %rightp = spirv.AccessChain %shared[%other{d}] : !spirv.ptr<!spirv.array<64 x i32>, Workgroup>, i32 -> !spirv.ptr<i32, Workgroup>
        \\      %left = spirv.Load "Workgroup" %mine : i32
        \\      %right = spirv.Load "Workgroup" %rightp : i32
        \\      %sum = {s} {s}(%left, %right) : (i32, i32) -> i32
        \\      spirv.Store "Workgroup" %mine, %sum : i32
        \\      spirv.Branch ^done
        \\    ^done:
        \\      spirv.mlir.merge
        \\    }}
        \\    spirv.ControlBarrier <Workgroup>, <Workgroup>, <AcquireRelease|WorkgroupMemory>
        \\
    , .{ width, width, width, width, width, width, width, width, width, width, width, width, width, call, root });
}
