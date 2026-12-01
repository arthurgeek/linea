//! Prove when an existing counted MIR loop can be printed as one SCF region.
const std = @import("std");
const mir = @import("../mir/mir.zig");
const IndexLoops = @import("../mir/index_loops.zig");

pub const Plan = struct {
    preheaders: []mir.IndexLoopId,
    hidden: []bool,

    /// The MIR verifier already establishes counter privacy and guarded entry.
    /// This answers the separate backend question: can the region remain one
    /// MLIR block, with no value defined inside escaping into the outer CFG?
    /// Work and scratch are O(instructions + blocks + loops) for this function.
    pub fn of(gpa: std.mem.Allocator, f: *const mir.Mir) std.mem.Allocator.Error!?Plan {
        if (f.index_loops.len == 0) return null;
        for (0..f.insts.len) |i| if (operands(f, mir.InstId.at(@intCast(i))) == null) return null;
        var checked = try IndexLoops.analyze(gpa, f);
        if (checked != .valid) return null;
        defer checked.valid.deinit(gpa);

        const starts = try gpa.alloc(?mir.BlockId, f.index_loops.len);
        defer gpa.free(starts);
        @memset(starts, null);
        const owners = try gpa.alloc(mir.IndexLoopId, f.insts.len);
        defer gpa.free(owners);
        @memset(owners, .none);
        const requested = try gpa.alloc(bool, f.blockCount());
        defer gpa.free(requested);
        @memset(requested, false);
        for (f.loop_requests) |request| requested[request.header.index()] = true;
        for (f.index_loops, 0..) |loop, ordinal| {
            if (requested[loop.header.index()]) continue;
            // Until the pipeline carries explicit index-width information,
            // require a bound valid for both 32-bit and 64-bit signed index.
            // Larger counts retain the original UInt64 CFG, not a source limit.
            if (loop.parent != .none or loop.past_last != ordinal + 1 or
                checked.valid.limit(mir.IndexLoopId.at(@intCast(ordinal))) > std.math.maxInt(i32) or
                checked.valid.blockOf(loop.step) != loop.body) continue;
            var floating_work = false;
            for (f.instsOf(loop.body)) |id| switch (f.tagOf(id)) {
                .add, .sub, .mul, .div, .neg => floating_work = floating_work or f.typeOf(id).isFloat(),
                else => {},
            };
            if (!floating_work) continue;
            const owner = mir.IndexLoopId.at(@intCast(ordinal));
            starts[ordinal] = checked.valid.blockOf(loop.initialize);
            for ([_]mir.BlockId{ loop.header, loop.body }) |block| {
                for (f.instsOf(block)) |id| owners[id.index()] = owner;
                owners[f.terminatorOf(block).index()] = owner;
            }
        }
        // Values from the original header dominate its exit, but would not
        // dominate outside an SCF region. Never silently move such a use.
        for (0..f.insts.len) |i| {
            const id = mir.InstId.at(@intCast(i));
            for (operands(f, id).?) |value| {
                if (value == .none) continue;
                const owner = owners[value.index()];
                if (owner != .none and owner != owners[i]) starts[owner.index()] = null;
            }
        }
        var count: usize = 0;
        for (starts) |start| if (start != null) {
            count += 1;
        };
        if (count == 0) return null;

        var result: Plan = .{ .preheaders = &.{}, .hidden = &.{} };
        errdefer result.deinit(gpa);
        result.preheaders = try gpa.alloc(mir.IndexLoopId, f.blocks.len);
        @memset(result.preheaders, .none);
        result.hidden = try gpa.alloc(bool, f.blocks.len);
        @memset(result.hidden, false);
        for (starts, 0..) |start, ordinal| if (start) |block| {
            result.preheaders[block.index()] = mir.IndexLoopId.at(@intCast(ordinal));
            result.hidden[f.index_loops[ordinal].header.index()] = true;
            result.hidden[f.index_loops[ordinal].body.index()] = true;
        };
        return result;
    }

    pub fn deinit(self: *Plan, gpa: std.mem.Allocator) void {
        gpa.free(self.preheaders);
        gpa.free(self.hidden);
        self.* = undefined;
    }

    pub fn at(self: Plan, block: mir.BlockId) mir.IndexLoopId {
        return self.preheaders[block.index()];
    }

    pub fn hides(self: Plan, block: mir.BlockId) bool {
        return self.hidden[block.index()];
    }
};

/// Only operations whose current emission stays in one block are eligible.
/// In particular, checks, narrowing, integer division, calls and future tags
/// keep the CFG path. No source checks or effects are erased by this plan.
fn operands(f: *const mir.Mir, id: mir.InstId) ?[2]mir.InstId {
    return switch (f.tagOf(id)) {
        .constant, .load, .addr_of, .jump => .{ .none, .none },
        .store => .{ f.storeOf(id).value, .none },
        .ret, .neg, .load_indirect => .{ f.unaryOf(id), .none },
        .branch => .{ f.branchOf(id).cond, .none },
        .add,
        .sub,
        .mul,
        .cmp_eq,
        .cmp_ne,
        .cmp_lt,
        .cmp_le,
        .cmp_gt,
        .cmp_ge,
        .field_addr,
        .store_indirect,
        .copy_value,
        .move_value,
        => blk: {
            const pair = f.binaryOf(id);
            break :blk .{ pair.lhs, pair.rhs };
        },
        .div => if (f.typeOf(id).isFloat()) blk: {
            const pair = f.binaryOf(id);
            break :blk .{ pair.lhs, pair.rhs };
        } else null,
        else => null,
    };
}

const Scenario = enum { ordinary, checked, header_escape, observed };

fn fixture(gpa: std.mem.Allocator, count: u64, scenario: Scenario) !mir.Mir {
    const span = @import("../support/span.zig").Span.empty;
    var b = mir.Mir.Builder.init(gpa);
    defer b.deinit();
    b.return_type = if (scenario == .header_escape) .u64 else .f32;
    const counter = try b.addLocal(.u64, .value);
    const accumulator = try b.addLocal(.f32, .value);
    const entry = try b.addBlock();
    const header = try b.addBlock();
    const body = try b.addBlock();
    const exit = try b.addBlock();
    const zero = try b.addInst(entry, .{ .tag = .constant, .ty = .u64, .span = span, .data = .{ .constant = 0 } });
    const initial_value = try b.addInst(entry, .{ .tag = .constant, .ty = .f32, .span = span, .data = .{ .constant = 0 } });
    _ = try b.addInst(entry, .{ .tag = .store, .ty = .f32, .span = span, .data = .{ .store = .{ .local = accumulator, .value = initial_value } } });
    const initialize = try b.addInst(entry, .{ .tag = .store, .ty = .u64, .span = span, .data = .{ .store = .{ .local = counter, .value = zero } } });
    _ = try b.setTerminator(entry, .{ .tag = .jump, .ty = .unit, .span = span, .data = .{ .target = header } });
    const position = try b.addInst(header, .{ .tag = .load, .ty = .u64, .span = span, .data = .{ .local = counter } });
    const limit = try b.addInst(header, .{ .tag = .constant, .ty = .u64, .span = span, .data = .{ .constant = count } });
    const less = try b.addInst(header, .{ .tag = .cmp_lt, .ty = .bool_, .span = span, .data = .{ .binary = .{ .lhs = position, .rhs = limit } } });
    _ = try b.setTerminator(header, .{ .tag = .branch, .ty = .unit, .span = span, .data = .{ .branch = .{ .cond = less, .then_block = body, .else_block = exit } } });
    const witness = try b.beginIndexLoop(.{ .parent = .none, .initialize = initialize, .position = position, .limit = limit, .header = header, .body = body, .exit = exit });
    const value = try b.addInst(body, .{ .tag = .load, .ty = .f32, .span = span, .data = .{ .local = accumulator } });
    const factor = try b.addInst(body, .{ .tag = .constant, .ty = .f32, .span = span, .data = .{ .constant = 0x3F000000 } });
    const product = try b.addInst(body, .{ .tag = .mul, .ty = .f32, .span = span, .data = .{ .binary = .{ .lhs = value, .rhs = factor } } });
    _ = try b.addInst(body, .{ .tag = .store, .ty = .f32, .span = span, .data = .{ .store = .{ .local = accumulator, .value = product } } });
    if (scenario == .observed) {
        const address = try b.addInst(body, .{ .tag = .addr_of, .result_role = .managed_address, .ty = .f32, .span = span, .data = .{ .local = accumulator } });
        _ = try b.addInst(body, .{ .tag = .benchmark_barrier, .ty = .unit, .span = span, .data = .{ .unary = address } });
    }
    const one = try b.addInst(body, .{ .tag = .constant, .ty = .u64, .span = span, .data = .{ .constant = 1 } });
    const next = try b.addInst(body, .{ .tag = .add, .ty = .u64, .span = span, .data = .{ .binary = .{ .lhs = position, .rhs = one } } });
    if (scenario == .checked) _ = try b.addInst(body, .{ .tag = .check, .ty = .u64, .span = span, .data = .{ .check = .{ .kind = .overflow, .value = next } } });
    const step = try b.addInst(body, .{ .tag = .store, .ty = .u64, .span = span, .data = .{ .store = .{ .local = counter, .value = next } } });
    _ = try b.setTerminator(body, .{ .tag = .jump, .ty = .unit, .span = span, .data = .{ .target = header } });
    b.endIndexLoop(witness, step);
    const answer = if (scenario == .header_escape) position else try b.addInst(exit, .{ .tag = .load, .ty = .f32, .span = span, .data = .{ .local = accumulator } });
    _ = try b.setTerminator(exit, .{ .tag = .ret, .ty = .unit, .span = span, .data = .{ .unary = answer } });
    return b.finish(entry, .from(0));
}

test "ordinary counted loops retain scalar floating work in a structured region" {
    const gpa = std.testing.allocator;
    for ([_]u64{ 0, 1, 17 }) |count| {
        var f = try fixture(gpa, count, .ordinary);
        defer f.deinit(gpa);
        var checked = try IndexLoops.analyze(gpa, &f);
        try std.testing.expect(checked == .valid);
        defer checked.valid.deinit(gpa);
        var plan = try Plan.of(gpa, &f);
        try std.testing.expect(plan != null);
        defer plan.?.deinit(gpa);
        try std.testing.expectEqual(mir.IndexLoopId.at(0), plan.?.at(f.entry));
        try std.testing.expect(plan.?.hides(f.index_loops[0].header));
        try std.testing.expect(plan.?.hides(f.index_loops[0].body));
        try std.testing.expect(!plan.?.hides(f.index_loops[0].exit));
    }
}

test "ordinary counted loops do not narrow a UInt64 bound beyond portable index" {
    const gpa = std.testing.allocator;
    for ([_]u64{ std.math.maxInt(i32), @as(u64, std.math.maxInt(i32)) + 1 }) |count| {
        var f = try fixture(gpa, count, .ordinary);
        defer f.deinit(gpa);
        var plan = try Plan.of(gpa, &f);
        defer if (plan) |*kept| kept.deinit(gpa);
        try std.testing.expectEqual(count == std.math.maxInt(i32), plan != null);
    }
}

test "ordinary counted loop region proofs release partial allocations" {
    const gpa = std.testing.allocator;
    var f = try fixture(gpa, 17, .ordinary);
    defer f.deinit(gpa);
    const AllocationCase = struct {
        fn run(allocator: std.mem.Allocator, function: *const mir.Mir) !void {
            var plan = (try Plan.of(allocator, function)) orelse return error.MissingRegion;
            defer plan.deinit(allocator);
            try std.testing.expectEqual(mir.IndexLoopId.at(0), plan.at(function.entry));
        }
    };
    try std.testing.checkAllAllocationFailures(gpa, AllocationCase.run, .{&f});
}

test "ordinary counted loops keep checked paths and escaping header values in CFG" {
    const gpa = std.testing.allocator;
    for ([_]Scenario{ .checked, .header_escape, .observed }) |scenario| {
        var f = try fixture(gpa, 17, scenario);
        defer f.deinit(gpa);
        var checked = try IndexLoops.analyze(gpa, &f);
        try std.testing.expect(checked == .valid);
        defer checked.valid.deinit(gpa);
        try std.testing.expect((try Plan.of(gpa, &f)) == null);
    }
}
