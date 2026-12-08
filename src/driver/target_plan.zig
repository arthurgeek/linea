//! Owned cost-only protocol boundary to the external LLVM target planner.
//! Region admission, source diagnostics and vector emission belong elsewhere.
const std = @import("std");
const TargetInfo = @import("target_info.zig").TargetInfo;
const Allocator = std.mem.Allocator;

const wire_protocol: u32 = 3;
const selection_policy: u32 = 1;

pub const RegionId = enum(u32) { _ };
pub const OperationId = enum(u32) { _ };
pub const NumericKind = enum { float, integer };
/// Kind and width describe the numeric operands of comparisons and the destination
/// of a conversion. A conversion also carries the source width.
pub const Operation = struct {
    id: OperationId,
    name: []const u8,
    kind: NumericKind,
    bits: u16,
    alignment: ?u32 = null,
    source_bits: ?u16 = null,
    dependencies: []const OperationId = &.{},
};
pub const Region = struct {
    id: RegionId,
    count: u64,
    operations: []const Operation,
    split_wider_vectors: bool = false,

    fn packetElementBits(self: Region) u16 {
        var widest: u16 = 0;
        var narrowest_memory: u16 = std.math.maxInt(u16);
        for (self.operations) |operation| {
            widest = @max(widest, operation.bits, operation.source_bits orelse 0);
            if (std.mem.eql(u8, operation.name, "load") or std.mem.eql(u8, operation.name, "store"))
                narrowest_memory = @min(narrowest_memory, operation.bits);
        }
        if (!self.split_wider_vectors) return widest;
        return @max(widest / 2, @min(widest, narrowest_memory));
    }
};
pub const Request = struct { target: *const TargetInfo, digest: []const u8, regions: []const Region };
pub const Cost = union(enum) { valid: u63, invalid };
pub const Candidate = struct {
    vf: u32,
    vector_cost: Cost,
    max_interleave: u32,
    prefer_umax_i32: bool,
    prefer_umax_i64: bool,
    scalar_affine: bool,
};
pub const Plan = struct { vf: u32, interleave: u32, scalar_cost: Cost, vector_cost: u63, candidates: []const Candidate };
pub const Refusal = union(enum) { unsupported_operation: OperationId, no_fixed_vector_candidate, invalid_vector_costs };
pub const RegionResult = struct { id: RegionId, outcome: union(enum) { plan: Plan, refused: Refusal } };
pub const Fingerprint = struct {
    protocol: u32 = wire_protocol,
    policy: u32 = selection_policy,
    helper_build: [32]u8,
    target: [32]u8,
    llvm_version: [3]u16 = .{ 21, 1, 8 },
};
pub const Response = struct {
    fingerprint: Fingerprint,
    /// Owned opaque proof/body binding; include this as well as fingerprint
    /// when a later caller keys a cache of concrete region plans.
    request_digest: []const u8,
    regions: []const RegionResult,
    by_id: std.AutoHashMapUnmanaged(RegionId, usize),
    pub fn get(self: *const Response, id: RegionId) ?*const RegionResult {
        return if (self.by_id.get(id)) |ordinal| &self.regions[ordinal] else null;
    }
};
pub const Failure = struct { kind: enum { protocol, target, tool }, reason: []const u8 };
pub const Reply = struct {
    storage: *std.heap.ArenaAllocator,
    value: union(enum) { ready: Response, failed: Failure },
    pub fn deinit(self: Reply) void {
        const gpa = self.storage.child_allocator;
        self.storage.deinit();
        gpa.destroy(self.storage);
    }
};

/// Validates with request-sized sparse indexes before writing any bytes.
/// Unknown operation names are serialized for the helper's located refusal.
/// Writer errors remain WriteFailed; only this function's own allocations
/// return OutOfMemory, independently of a writer's chosen backing allocator.
pub fn writeRequest(gpa: Allocator, writer: *std.Io.Writer, request: Request) !void {
    try validateRequest(gpa, request);
    try writer.print("{{\"protocol\":{d},\"policy\":{d},\"request_digest\":", .{ wire_protocol, selection_policy });
    try std.json.Stringify.value(request.digest, .{}, writer);
    try writer.writeAll(",\"target\":");
    try std.json.Stringify.value(.{ .triple = request.target.triple, .layout = request.target.layout, .cpu = request.target.cpu, .features = request.target.features }, .{}, writer);
    try writer.writeAll(",\"regions\":[");
    for (request.regions, 0..) |region, ordinal| {
        if (ordinal != 0) try writer.writeByte(',');
        try writer.print("{{\"id\":{d},\"count\":{d}", .{ @intFromEnum(region.id), region.count });
        if (region.split_wider_vectors) try writer.writeAll(",\"split_wider_vectors\":true");
        try writer.writeAll(",\"ops\":[");
        for (region.operations, 0..) |operation, index| {
            if (index != 0) try writer.writeByte(',');
            try writer.print("{{\"id\":{d},\"op\":", .{@intFromEnum(operation.id)});
            try std.json.Stringify.value(operation.name, .{}, writer);
            try writer.writeAll(",\"kind\":");
            try std.json.Stringify.value(operation.kind, .{}, writer);
            try writer.print(",\"bits\":{d}", .{operation.bits});
            if (operation.source_bits) |bits| try writer.print(",\"source_bits\":{d}", .{bits});
            if (operation.alignment) |alignment| try writer.print(",\"alignment\":{d}", .{alignment});
            try writer.writeAll(",\"deps\":[");
            for (operation.dependencies, 0..) |dependency, at| {
                if (at != 0) try writer.writeByte(',');
                try writer.print("{d}", .{@intFromEnum(dependency)});
            }
            try writer.writeAll("]}");
        }
        try writer.writeAll("]}");
    }
    try writer.writeAll("]}");
}

/// Owns every retained byte. A well-formed helper error (exits2/3/4) is a
/// failed Reply, distinct from a located region refusal in an exit0 batch.
/// InvalidResponse includes malformed/mismatched/unstructured process output;
/// launching the subprocess and diagnosing source execution are caller duties.
pub fn parseResponse(gpa: Allocator, request: Request, exit_code: u8, text: []const u8) error{ OutOfMemory, InvalidRequest, InvalidResponse }!Reply {
    try validateRequest(gpa, request);
    const parsed = std.json.parseFromSlice(std.json.Value, gpa, text, .{ .allocate = .alloc_always, .duplicate_field_behavior = .@"error" }) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return error.InvalidResponse,
    };
    errdefer parsed.deinit();
    const alloc = parsed.arena.allocator();
    const root = try object(parsed.value);
    if (try number(root, "protocol") != wire_protocol) return error.InvalidResponse;
    const status = try string(root, "status");
    if (!std.mem.eql(u8, status, "ok")) {
        try keys(root, &.{ "protocol", "status", "reason" });
        const kind: @FieldType(Failure, "kind") = if (exit_code == 2 and std.mem.eql(u8, status, "protocol_error")) .protocol else if (exit_code == 3 and std.mem.eql(u8, status, "target_error")) .target else if (exit_code == 4 and std.mem.eql(u8, status, "tool_error")) .tool else return error.InvalidResponse;
        return .{ .storage = parsed.arena, .value = .{ .failed = .{ .kind = kind, .reason = try string(root, "reason") } } };
    }
    if (exit_code != 0) return error.InvalidResponse;
    try keys(root, &.{ "protocol", "policy", "status", "request_digest", "target", "target_identity", "helper_build_id", "llvm_version", "semantic_legality_certified", "fixed_register_bits", "regions" });
    if (try number(root, "policy") != selection_policy or !std.mem.eql(u8, try string(root, "request_digest"), request.digest) or
        !std.mem.eql(u8, try string(root, "llvm_version"), "21.1.8") or try boolean(root, "semantic_legality_certified")) return error.InvalidResponse;
    const target = try object(try field(root, "target"));
    try keys(target, &.{ "triple", "layout", "cpu", "features" });
    if (!std.mem.eql(u8, try string(target, "triple"), request.target.triple) or !std.mem.eql(u8, try string(target, "layout"), request.target.layout) or
        !optionalEqual(try optionalString(target, "cpu"), request.target.cpu) or !optionalEqual(try optionalString(target, "features"), request.target.features)) return error.InvalidResponse;
    const target_identity = try digest(try string(root, "target_identity"));
    if (!std.mem.eql(u8, &target_identity, &targetIdentity(request.target))) return error.InvalidResponse;
    const fingerprint: Fingerprint = .{ .helper_build = try digest(try string(root, "helper_build_id")), .target = target_identity };
    const fixed_bits = try number(root, "fixed_register_bits");
    const raw_regions = try array(try field(root, "regions"));
    if (raw_regions.len != request.regions.len) return error.InvalidResponse;
    const regions = try alloc.alloc(RegionResult, request.regions.len);
    var index: std.AutoHashMapUnmanaged(RegionId, usize) = .empty;
    // One sparse domain index for the actual requested regions, never program IDs.
    for (request.regions, 0..) |region, ordinal| try index.put(alloc, region.id, ordinal);
    const seen = try alloc.alloc(bool, regions.len);
    @memset(seen, false);
    for (raw_regions) |raw| {
        const row = try object(raw);
        const region_id: RegionId = @enumFromInt(try unsigned32(row, "id"));
        const ordinal = index.get(region_id) orelse return error.InvalidResponse;
        if (seen[ordinal]) return error.InvalidResponse;
        seen[ordinal] = true;
        const input = request.regions[ordinal];
        const cap = @min(fixed_bits / input.packetElementBits(), input.count);
        const row_status = try string(row, "status");
        if (std.mem.eql(u8, row_status, "refused")) {
            const reason = try string(row, "reason");
            const refusal: Refusal = if (std.mem.eql(u8, reason, "unsupported_operation")) blk: {
                try keys(row, &.{ "id", "status", "reason", "operation_id" });
                const operation_id: OperationId = @enumFromInt(try unsigned32(row, "operation_id"));
                var found = false;
                for (input.operations) |operation| found = found or operation.id == operation_id;
                if (!found) return error.InvalidResponse;
                break :blk .{ .unsupported_operation = operation_id };
            } else blk: {
                try keys(row, &.{ "id", "status", "reason", "candidates" });
                const candidates = try parseCandidates(alloc, try field(row, "candidates"), cap);
                if (std.mem.eql(u8, reason, "no_fixed_vector_candidate")) {
                    if (cap >= 2 or candidates.len != 0) return error.InvalidResponse;
                    break :blk .no_fixed_vector_candidate;
                }
                if (!std.mem.eql(u8, reason, "invalid_vector_costs") or candidates.len == 0) return error.InvalidResponse;
                for (candidates) |candidate| if (candidate.vector_cost == .valid) return error.InvalidResponse;
                break :blk .invalid_vector_costs;
            };
            regions[ordinal] = .{ .id = region_id, .outcome = .{ .refused = refusal } };
        } else if (std.mem.eql(u8, row_status, "plan")) {
            try keys(row, &.{ "id", "status", "candidates", "vf", "if", "tail", "cost_model", "scalar_cost", "vector_cost", "latency_cost", "register_pressure", "interleave_reason", "legalization" });
            const candidates = try parseCandidates(alloc, try field(row, "candidates"), cap);
            const vf = try object(try field(row, "vf"));
            try keys(vf, &.{ "minimum_lanes", "scalable" });
            const lanes = try unsigned32(vf, "minimum_lanes");
            if (lanes < 2 or !std.math.isPowerOfTwo(lanes) or lanes > cap or try boolean(vf, "scalable") or try number(row, "if") != 1) return error.InvalidResponse;
            for ([_][2][]const u8{ .{ "tail", "scalar_cleanup" }, .{ "cost_model", "throughput_only_if1" }, .{ "interleave_reason", "latency_and_register_pressure_unavailable" }, .{ "legalization", "target_backend_not_certified_by_cost_query" } }) |expected|
                if (!std.mem.eql(u8, try string(row, expected[0]), expected[1])) return error.InvalidResponse;
            try uncertainty(try field(row, "latency_cost"));
            try uncertainty(try field(row, "register_pressure"));
            const selected_cost = try parseCost(try field(row, "vector_cost"));
            if (selected_cost != .valid) return error.InvalidResponse;
            var matched = false;
            for (candidates) |candidate| if (candidate.vf == lanes) {
                if (candidate.vector_cost != .valid or candidate.vector_cost.valid != selected_cost.valid) return error.InvalidResponse;
                matched = true;
            };
            if (!matched) return error.InvalidResponse;
            regions[ordinal] = .{ .id = region_id, .outcome = .{ .plan = .{ .vf = lanes, .interleave = 1, .scalar_cost = try parseCost(try field(row, "scalar_cost")), .vector_cost = selected_cost.valid, .candidates = candidates } } };
        } else return error.InvalidResponse;
    }
    return .{ .storage = parsed.arena, .value = .{ .ready = .{ .fingerprint = fingerprint, .request_digest = try string(root, "request_digest"), .regions = regions, .by_id = index } } };
}

fn validateRequest(gpa: Allocator, request: Request) !void {
    if (request.digest.len == 0 or request.target.triple.len == 0 or request.target.layout.len == 0) return error.InvalidRequest;
    var regions: std.AutoHashMapUnmanaged(RegionId, void) = .empty;
    defer regions.deinit(gpa);
    for (request.regions) |region| {
        const entry = try regions.getOrPut(gpa, region.id);
        if (entry.found_existing or region.operations.len == 0) return error.InvalidRequest;
        var operations: std.AutoHashMapUnmanaged(OperationId, void) = .empty;
        defer operations.deinit(gpa);
        for (region.operations) |operation| {
            if (operation.name.len == 0 or
                (operation.kind == .float and operation.bits != 32 and operation.bits != 64) or
                (operation.kind == .integer and operation.bits != 1 and operation.bits != 8 and operation.bits != 16 and operation.bits != 32 and operation.bits != 64)) return error.InvalidRequest;
            const widening = std.mem.eql(u8, operation.name, "float_extend");
            const narrowing = std.mem.eql(u8, operation.name, "float_truncate");
            const from_integer = std.mem.eql(u8, operation.name, "sitofp") or std.mem.eql(u8, operation.name, "uitofp");
            const to_integer = std.mem.eql(u8, operation.name, "fptosi") or std.mem.eql(u8, operation.name, "fptoui");
            if (to_integer) {
                const source = operation.source_bits orelse return error.InvalidRequest;
                if (operation.kind != .integer or operation.bits == 1 or (source != 32 and source != 64)) return error.InvalidRequest;
            } else if (widening or narrowing or from_integer) {
                const source = operation.source_bits orelse return error.InvalidRequest;
                if (operation.kind != .float or
                    (widening and (source != 32 or operation.bits != 64)) or
                    (narrowing and (source != 64 or operation.bits != 32)) or
                    (from_integer and source != 8 and source != 16 and source != 32 and source != 64)) return error.InvalidRequest;
            } else if (operation.source_bits != null) return error.InvalidRequest;
            for (operation.dependencies) |dependency| if (!operations.contains(dependency)) return error.InvalidRequest;
            const known = try operations.getOrPut(gpa, operation.id);
            if (known.found_existing) return error.InvalidRequest;
            const pair = std.mem.eql(u8, operation.name, "affine_store_pair");
            if (pair and operation.kind != .float) return error.InvalidRequest;
            const memory = pair or std.mem.eql(u8, operation.name, "load") or std.mem.eql(u8, operation.name, "store") or std.mem.eql(u8, operation.name, "gather") or std.mem.eql(u8, operation.name, "scatter") or std.mem.eql(u8, operation.name, "affine_load") or std.mem.eql(u8, operation.name, "affine_store");
            if (memory) {
                const alignment = operation.alignment orelse return error.InvalidRequest;
                if (alignment == 0 or !std.math.isPowerOfTwo(alignment)) return error.InvalidRequest;
            } else if (operation.alignment != null) return error.InvalidRequest;
        }
    }
}

const Invalid = error{InvalidResponse};
const Object = std.json.ObjectMap;
fn object(value: std.json.Value) Invalid!Object {
    return if (value == .object) value.object else error.InvalidResponse;
}
fn array(value: std.json.Value) Invalid![]const std.json.Value {
    return if (value == .array) value.array.items else error.InvalidResponse;
}
fn field(value: Object, name: []const u8) Invalid!std.json.Value {
    return value.get(name) orelse error.InvalidResponse;
}
fn string(value: Object, name: []const u8) Invalid![]const u8 {
    const item = try field(value, name);
    return if (item == .string) item.string else error.InvalidResponse;
}
fn optionalString(value: Object, name: []const u8) Invalid!?[]const u8 {
    const item = try field(value, name);
    return switch (item) {
        .null => null,
        .string => item.string,
        else => error.InvalidResponse,
    };
}
fn optionalEqual(a: ?[]const u8, b: ?[]const u8) bool {
    if (a == null or b == null) return a == null and b == null;
    return std.mem.eql(u8, a.?, b.?);
}
fn number(value: Object, name: []const u8) Invalid!u63 {
    const item = try field(value, name);
    if (item != .integer or item.integer < 0) return error.InvalidResponse;
    return @intCast(item.integer);
}
fn unsigned32(value: Object, name: []const u8) Invalid!u32 {
    return std.math.cast(u32, try number(value, name)) orelse error.InvalidResponse;
}
fn boolean(value: Object, name: []const u8) Invalid!bool {
    const item = try field(value, name);
    return if (item == .bool) item.bool else error.InvalidResponse;
}
fn keys(value: Object, names: []const []const u8) Invalid!void {
    var iterator = value.iterator();
    while (iterator.next()) |entry| {
        var known = false;
        for (names) |name| known = known or std.mem.eql(u8, entry.key_ptr.*, name);
        if (!known) return error.InvalidResponse;
    }
}
fn digest(text: []const u8) Invalid![32]u8 {
    if (text.len != 64) return error.InvalidResponse;
    var bytes: [32]u8 = undefined;
    _ = std.fmt.hexToBytes(&bytes, text) catch return error.InvalidResponse;
    return bytes;
}
/// Matches the native helper's ordered S + decimal-length + ':' + bytes / N
/// framing. Target facts come only from the existing production CC probe.
pub fn targetIdentity(target: *const TargetInfo) [32]u8 {
    var hash = std.crypto.hash.sha2.Sha256.init(.{});
    for ([_]?[]const u8{ target.triple, target.layout, target.cpu, target.features }) |part| {
        hash.update(if (part != null) "S" else "N");
        if (part) |bytes| {
            var length: [32]u8 = undefined;
            hash.update(std.fmt.bufPrint(&length, "{d}:", .{bytes.len}) catch unreachable);
            hash.update(bytes);
        }
    }
    var result: [32]u8 = undefined;
    hash.final(&result);
    return result;
}
fn parseCost(value: std.json.Value) Invalid!Cost {
    const cost = try object(value);
    const status = try string(cost, "status");
    if (std.mem.eql(u8, status, "valid")) {
        try keys(cost, &.{ "status", "value" });
        return .{ .valid = try number(cost, "value") };
    }
    if (!std.mem.eql(u8, status, "invalid")) return error.InvalidResponse;
    try keys(cost, &.{"status"});
    return .invalid;
}
fn uncertainty(value: std.json.Value) Invalid!void {
    const unknown = try object(value);
    try keys(unknown, &.{ "status", "reason" });
    if (!std.mem.eql(u8, try string(unknown, "status"), "unknown") or !std.mem.eql(u8, try string(unknown, "reason"), "not_modeled_in_v1")) return error.InvalidResponse;
}
fn parseCandidates(gpa: Allocator, value: std.json.Value, cap: u64) ![]const Candidate {
    const raw = try array(value);
    // The candidate count is bounded by the protocol's u32 VF, not hardware
    // constants. Validate exactly the helper policy's complete fixed candidate set.
    var expected_count: usize = 0;
    var expected_vf: u64 = 2;
    while (expected_vf <= cap and expected_vf <= std.math.maxInt(u32)) : (expected_vf *= 2) expected_count += 1;
    if (raw.len != expected_count) return error.InvalidResponse;
    const candidates = try gpa.alloc(Candidate, raw.len);
    var seen: u32 = 0;
    for (raw, candidates) |item, *candidate| {
        const row = try object(item);
        try keys(row, &.{ "vf", "vector_cost", "max_interleave", "prefer_umax_i32", "prefer_umax_i64", "scalar_affine" });
        const vf = try unsigned32(row, "vf");
        if (vf < 2 or !std.math.isPowerOfTwo(vf) or vf > cap) return error.InvalidResponse;
        const bit = @as(u32, 1) << @as(u5, @intCast(@ctz(vf)));
        if (seen & bit != 0) return error.InvalidResponse;
        seen |= bit;
        const maximum = try unsigned32(row, "max_interleave");
        if (maximum == 0) return error.InvalidResponse;
        candidate.* = .{
            .vf = vf,
            .vector_cost = try parseCost(try field(row, "vector_cost")),
            .max_interleave = maximum,
            .prefer_umax_i32 = try boolean(row, "prefer_umax_i32"),
            .prefer_umax_i64 = try boolean(row, "prefer_umax_i64"),
            .scalar_affine = try boolean(row, "scalar_affine"),
        };
    }
    return candidates;
}

const fixture_target: TargetInfo = .{
    .storage = &.{},
    .triple = "aarch64-unknown-linux-gnu",
    .layout = "e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32",
    .cpu = "generic",
    .features = "+ete,+fp-armv8,+neon,+trbe,+v8a,-fmv",
};
const fixture_operations = [_]Operation{
    .{ .id = @enumFromInt(1), .name = "load", .kind = .float, .bits = 32, .alignment = 4 },
    .{ .id = @enumFromInt(2), .name = "broadcast", .kind = .float, .bits = 32 },
    .{ .id = @enumFromInt(3), .name = "add", .kind = .float, .bits = 32, .dependencies = &.{ @enumFromInt(1), @enumFromInt(2) } },
    .{ .id = @enumFromInt(4), .name = "lt", .kind = .float, .bits = 32, .dependencies = &.{@enumFromInt(3)} },
    .{ .id = @enumFromInt(5), .name = "select", .kind = .float, .bits = 32, .dependencies = &.{ @enumFromInt(4), @enumFromInt(3) } },
    .{ .id = @enumFromInt(6), .name = "store", .kind = .float, .bits = 32, .alignment = 4, .dependencies = &.{@enumFromInt(5)} },
};
const fixture_regions = [_]Region{.{ .id = @enumFromInt(19), .count = 65536, .operations = &fixture_operations }};
const fixture_request: Request = .{ .target = &fixture_target, .digest = "caller-owned-proof-digest", .regions = &fixture_regions };
// Exact successful native LLVM21 helper response, not a synthesized plan oracle.
const fixture_response =
    \\{"fixed_register_bits":128,"helper_build_id":"a996f87f802407c5bc93b490db0f2f9e2fa10d090fd154d7ab0f990b9d2665ec","llvm_version":"21.1.8","policy":1,"protocol":3,"regions":[{"candidates":[{"max_interleave":2,"prefer_umax_i32":true,"prefer_umax_i64":true,"scalar_affine":false,"vector_cost":{"status":"valid","value":6},"vf":2},{"max_interleave":2,"prefer_umax_i32":true,"prefer_umax_i64":false,"scalar_affine":false,"vector_cost":{"status":"valid","value":6},"vf":4}],"cost_model":"throughput_only_if1","id":19,"if":1,"interleave_reason":"latency_and_register_pressure_unavailable","latency_cost":{"reason":"not_modeled_in_v1","status":"unknown"},"legalization":"target_backend_not_certified_by_cost_query","register_pressure":{"reason":"not_modeled_in_v1","status":"unknown"},"scalar_cost":{"status":"valid","value":5},"status":"plan","tail":"scalar_cleanup","vector_cost":{"status":"valid","value":6},"vf":{"minimum_lanes":4,"scalable":false}}],"request_digest":"caller-owned-proof-digest","semantic_legality_certified":false,"status":"ok","target":{"cpu":"generic","features":"+ete,+fp-armv8,+neon,+trbe,+v8a,-fmv","layout":"e-m:e-p270:32:32-p271:32:32-p272:64:64-i8:8:32-i16:16:32-i64:64-i128:128-n32:64-S128-Fn32","triple":"aarch64-unknown-linux-gnu"},"target_identity":"44e459578c30fef0ce49291f80797dd01cf3bfaaaac6b61d7a6d9d15280fde2a"}
;

test "target plan adapter writes typed requests without hiding unknown operations" {
    const gpa = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    try writeRequest(gpa, &output.writer, fixture_request);
    const written = try std.json.parseFromSlice(std.json.Value, gpa, output.written(), .{});
    defer written.deinit();
    try std.testing.expect(written.value.object.contains("protocol"));
    try std.testing.expectEqual(@as(i64, 3), written.value.object.get("protocol").?.integer);
    const region = written.value.object.get("regions").?.array.items[0].object;
    try std.testing.expectEqual(@as(i64, 19), region.get("id").?.integer);
    try std.testing.expectEqual(@as(i64, 65536), region.get("count").?.integer);
    try std.testing.expectEqual(@as(usize, 6), region.get("ops").?.array.items.len);
    var unknown = fixture_operations[0];
    unknown.name = "opaque_call";
    unknown.alignment = null;
    const regions = [_]Region{.{ .id = @enumFromInt(19), .count = 65536, .operations = &.{unknown} }};
    var opaque_output: std.Io.Writer.Allocating = .init(gpa);
    defer opaque_output.deinit();
    try writeRequest(gpa, &opaque_output.writer, .{ .target = &fixture_target, .digest = "quote\"\\\n", .regions = &regions });
    try std.testing.expect(std.mem.indexOf(u8, opaque_output.written(), "opaque_call") != null);
}

test "target plan adapter parses real native plan and owns all retained data" {
    const gpa = std.testing.allocator;
    const bytes = try gpa.dupe(u8, fixture_response);
    defer gpa.free(bytes);
    const reply = try parseResponse(gpa, fixture_request, 0, bytes);
    defer reply.deinit();
    @memset(bytes, 'x');
    try std.testing.expect(reply.value == .ready);
    const ready = reply.value.ready;
    try std.testing.expectEqualStrings(fixture_request.digest, ready.request_digest);
    const plan = ready.get(@enumFromInt(19)).?.outcome.plan;
    try std.testing.expectEqual(@as(u32, 4), plan.vf);
    try std.testing.expectEqual(@as(u63, 6), plan.vector_cost);
    try std.testing.expectEqual(@as(usize, 2), plan.candidates.len);
}

test "target plan adapter bounds every candidate by the retained iteration extent" {
    const gpa = std.testing.allocator;
    for ([_]u64{ 0, 1, 2, 3 }) |count| {
        var region = fixture_regions[0];
        region.count = count;
        const request: Request = .{ .target = &fixture_target, .digest = fixture_request.digest, .regions = &.{region} };
        // A valid plan for a larger body cannot become this body's plan:
        // even an unselected over-wide candidate violates the cost query.
        try std.testing.expectError(error.InvalidResponse, parseResponse(gpa, request, 0, fixture_response));
        if (count < 2) {
            const text = try changed(gpa, regionBody(), "{\"id\":19,\"status\":\"refused\",\"reason\":\"no_fixed_vector_candidate\",\"candidates\":[]}");
            defer gpa.free(text);
            const reply = try parseResponse(gpa, request, 0, text);
            defer reply.deinit();
            try std.testing.expect(reply.value.ready.regions[0].outcome.refused == .no_fixed_vector_candidate);
        } else {
            const narrowed = try changed(gpa, ",{\"max_interleave\":2,\"prefer_umax_i32\":true,\"prefer_umax_i64\":false,\"scalar_affine\":false,\"vector_cost\":{\"status\":\"valid\",\"value\":6},\"vf\":4}", "");
            defer gpa.free(narrowed);
            const text = try std.mem.replaceOwned(u8, gpa, narrowed, "\"minimum_lanes\":4", "\"minimum_lanes\":2");
            defer gpa.free(text);
            const reply = try parseResponse(gpa, request, 0, text);
            defer reply.deinit();
            const plan = reply.value.ready.regions[0].outcome.plan;
            try std.testing.expectEqual(@as(u32, 2), plan.vf);
            try std.testing.expectEqual(@as(usize, 1), plan.candidates.len);
        }
    }
    var region = fixture_regions[0];
    region.count = std.math.maxInt(u64);
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    try writeRequest(gpa, &output.writer, .{ .target = &fixture_target, .digest = fixture_request.digest, .regions = &.{region} });
    try std.testing.expect(std.mem.indexOf(u8, output.written(), "\"count\":18446744073709551615") != null);
}

fn changed(gpa: Allocator, before: []const u8, after: []const u8) ![]u8 {
    std.debug.assert(std.mem.count(u8, fixture_response, before) != 0);
    return std.mem.replaceOwned(u8, gpa, fixture_response, before, after);
}

fn regionBody() []const u8 {
    const start = std.mem.indexOf(u8, fixture_response, "\"regions\":[").? + "\"regions\":[".len;
    const end = std.mem.indexOf(u8, fixture_response, "],\"request_digest\"").?;
    return fixture_response[start..end];
}

test "target plan adapter rejects malformed binding IDs candidates and costs" {
    const cases = [_][2][]const u8{
        .{ "\"protocol\":3", "\"protocol\":2" },
        .{ "\"policy\":1", "\"policy\":2" },
        .{ "caller-owned-proof-digest", "different-proof" },
        .{ "\"cpu\":\"generic\"", "\"cpu\":null" },
        .{ "44e459578c30fef0ce49291f80797dd01cf3bfaaaac6b61d7a6d9d15280fde2a", "04e459578c30fef0ce49291f80797dd01cf3bfaaaac6b61d7a6d9d15280fde2a" },
        .{ "a996f87f802407c5bc93b490db0f2f9e2fa10d090fd154d7ab0f990b9d2665ec", "not-a-fingerprint" },
        .{ "21.1.8", "21.1.7" },
        .{ "\"semantic_legality_certified\":false", "\"semantic_legality_certified\":true" },
        .{ "\"id\":19", "\"id\":20" },
        .{ "\"minimum_lanes\":4", "\"minimum_lanes\":3" },
        .{ "\"minimum_lanes\":4", "\"minimum_lanes\":8" },
        .{ "\"scalable\":false", "\"scalable\":true" },
        .{ "\"if\":1", "\"if\":2" },
        .{ "\"max_interleave\":2", "\"max_interleave\":0" },
        .{ "\"prefer_umax_i32\":true", "\"prefer_umax_i32\":1" },
        .{ "\"prefer_umax_i64\":false,", "" },
        .{ "\"scalar_affine\":false,", "" },
        .{ "\"vf\":2", "\"vf\":4" },
        .{ "\"vector_cost\":{\"status\":\"valid\",\"value\":6},\"vf\":{", "\"vector_cost\":{\"status\":\"invalid\",\"value\":0},\"vf\":{" },
        .{ "\"vector_cost\":{\"status\":\"valid\",\"value\":6},\"vf\":{", "\"vector_cost\":{\"status\":\"valid\",\"value\":0},\"vf\":{" },
        .{ "\"value\":6", "\"value\":-1" },
        .{ "\"protocol\":3", "\"protocol\":3,\"protocol\":3" },
        .{ "\"protocol\":3", "\"protocol\":3,\"unexpected\":true" },
    };
    for (cases) |case| {
        const text = try changed(std.testing.allocator, case[0], case[1]);
        defer std.testing.allocator.free(text);
        try std.testing.expectError(error.InvalidResponse, parseResponse(std.testing.allocator, fixture_request, 0, text));
    }
    for ([_][]const u8{ "{", "[]", "{}" }) |text|
        try std.testing.expectError(error.InvalidResponse, parseResponse(std.testing.allocator, fixture_request, 0, text));
    const missing = try changed(std.testing.allocator, regionBody(), "");
    defer std.testing.allocator.free(missing);
    try std.testing.expectError(error.InvalidResponse, parseResponse(std.testing.allocator, fixture_request, 0, missing));
    const duplicated = try std.mem.concat(std.testing.allocator, u8, &.{ regionBody(), ",", regionBody() });
    defer std.testing.allocator.free(duplicated);
    const duplicate = try changed(std.testing.allocator, regionBody(), duplicated);
    defer std.testing.allocator.free(duplicate);
    try std.testing.expectError(error.InvalidResponse, parseResponse(std.testing.allocator, fixture_request, 0, duplicate));
}

test "target plan adapter preserves zero invalid and structured failure distinctions" {
    const gpa = std.testing.allocator;
    const zero = try changed(gpa, "\"scalar_cost\":{\"status\":\"valid\",\"value\":5}", "\"scalar_cost\":{\"status\":\"valid\",\"value\":0}");
    defer gpa.free(zero);
    const first = try parseResponse(gpa, fixture_request, 0, zero);
    defer first.deinit();
    try std.testing.expectEqual(Cost{ .valid = 0 }, first.value.ready.regions[0].outcome.plan.scalar_cost);
    const invalid = try changed(gpa, "\"scalar_cost\":{\"status\":\"valid\",\"value\":5}", "\"scalar_cost\":{\"status\":\"invalid\"}");
    defer gpa.free(invalid);
    const second = try parseResponse(gpa, fixture_request, 0, invalid);
    defer second.deinit();
    try std.testing.expect(second.value.ready.regions[0].outcome.plan.scalar_cost == .invalid);
    for ([_]u8{ 2, 3, 4 }) |exit_code| {
        const status = switch (exit_code) {
            2 => "protocol_error",
            3 => "target_error",
            else => "tool_error",
        };
        const text = try std.fmt.allocPrint(gpa, "{{\"protocol\":3,\"status\":\"{s}\",\"reason\":\"owned reason\"}}", .{status});
        defer gpa.free(text);
        const reply = try parseResponse(gpa, fixture_request, exit_code, text);
        defer reply.deinit();
        try std.testing.expect(reply.value == .failed);
        try std.testing.expectEqualStrings("owned reason", reply.value.failed.reason);
        try std.testing.expectError(error.InvalidResponse, parseResponse(gpa, fixture_request, 0, text));
    }
}

test "target plan adapter validates requests and binds op refusals to their region" {
    const gpa = std.testing.allocator;
    var output: std.Io.Writer.Allocating = .init(gpa);
    defer output.deinit();
    const duplicate_regions = [_]Region{ fixture_regions[0], fixture_regions[0] };
    try std.testing.expectError(error.InvalidRequest, writeRequest(gpa, &output.writer, .{ .target = &fixture_target, .digest = "x", .regions = &duplicate_regions }));
    var operation = fixture_operations[0];
    operation.dependencies = &.{@enumFromInt(999)};
    const bad = [_]Region{.{ .id = @enumFromInt(19), .count = 65536, .operations = &.{operation} }};
    try std.testing.expectError(error.InvalidRequest, writeRequest(gpa, &output.writer, .{ .target = &fixture_target, .digest = "x", .regions = &bad }));
    operation.dependencies = &.{};
    operation.name = "opaque_call";
    operation.alignment = null;
    const opaque_regions = [_]Region{.{ .id = @enumFromInt(19), .count = 65536, .operations = &.{operation} }};
    const text = try changed(gpa, regionBody(), "{\"id\":19,\"status\":\"refused\",\"reason\":\"unsupported_operation\",\"operation_id\":1}");
    defer gpa.free(text);
    const reply = try parseResponse(gpa, .{ .target = &fixture_target, .digest = fixture_request.digest, .regions = &opaque_regions }, 0, text);
    defer reply.deinit();
    try std.testing.expectEqual(@as(OperationId, @enumFromInt(1)), reply.value.ready.regions[0].outcome.refused.unsupported_operation);
    const foreign = try changed(gpa, regionBody(), "{\"id\":19,\"status\":\"refused\",\"reason\":\"unsupported_operation\",\"operation_id\":999}");
    defer gpa.free(foreign);
    try std.testing.expectError(error.InvalidResponse, parseResponse(gpa, fixture_request, 0, foreign));
}

fn allocationCase(gpa: Allocator) !void {
    // Keep writer I/O failures outside the adapter's allocation-failure domain.
    // This fixture-sized buffer exceeds this fixture's serialized request.
    var bytes: [fixture_response.len]u8 = undefined;
    var output = std.Io.Writer.fixed(&bytes);
    try writeRequest(gpa, &output, fixture_request);
    const reply = try parseResponse(gpa, fixture_request, 0, fixture_response);
    defer reply.deinit();
    try std.testing.expectEqual(@as(u32, 4), reply.value.ready.regions[0].outcome.plan.vf);
}

test "target plan adapter owns output across every refused allocation" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, allocationCase, .{});
}

test "target plan adapter propagates writer failure without classifying it as allocation failure" {
    var bytes: [0]u8 = .{};
    var output = std.Io.Writer.fixed(&bytes);
    try std.testing.expectError(error.WriteFailed, writeRequest(std.testing.allocator, &output, fixture_request));
}

test "target plan adapter matches multiple region IDs independent of response order" {
    const gpa = std.testing.allocator;
    const inputs = [_]Region{ fixture_regions[0], .{ .id = @enumFromInt(7), .count = 65536, .operations = &fixture_operations } };
    const request: Request = .{ .target = &fixture_target, .digest = fixture_request.digest, .regions = &inputs };
    const other = try std.mem.replaceOwned(u8, gpa, regionBody(), "\"id\":19", "\"id\":7");
    defer gpa.free(other);
    const reversed = try std.mem.concat(gpa, u8, &.{ other, ",", regionBody() });
    defer gpa.free(reversed);
    const text = try changed(gpa, regionBody(), reversed);
    defer gpa.free(text);
    const reply = try parseResponse(gpa, request, 0, text);
    defer reply.deinit();
    try std.testing.expectEqual(inputs[0].id, reply.value.ready.regions[0].id);
    try std.testing.expectEqual(inputs[1].id, reply.value.ready.regions[1].id);
    try std.testing.expectEqual(@as(u32, 4), reply.value.ready.get(@enumFromInt(7)).?.outcome.plan.vf);
    const duplicate_rows = try std.mem.concat(gpa, u8, &.{ regionBody(), ",", regionBody() });
    defer gpa.free(duplicate_rows);
    const duplicate = try changed(gpa, regionBody(), duplicate_rows);
    defer gpa.free(duplicate);
    try std.testing.expectError(error.InvalidResponse, parseResponse(gpa, request, 0, duplicate));
    // An operation ID from another requested region must not satisfy a
    // refusal in this region, even when all region IDs/cardinalities match.
    const local_op = [_]Operation{.{ .id = @enumFromInt(999), .name = "opaque_call", .kind = .float, .bits = 32 }};
    const scoped = [_]Region{ fixture_regions[0], .{ .id = @enumFromInt(7), .count = 65536, .operations = &local_op } };
    const scoped_rows = "{\"id\":19,\"status\":\"refused\",\"reason\":\"unsupported_operation\",\"operation_id\":999},{\"id\":7,\"status\":\"refused\",\"reason\":\"unsupported_operation\",\"operation_id\":999}";
    const foreign = try changed(gpa, regionBody(), scoped_rows);
    defer gpa.free(foreign);
    try std.testing.expectError(error.InvalidResponse, parseResponse(gpa, .{ .target = &fixture_target, .digest = fixture_request.digest, .regions = &scoped }, 0, foreign));
}

fn failureAllocationCase(gpa: Allocator) !void {
    const reply = try parseResponse(gpa, fixture_request, 4, "{\"protocol\":3,\"status\":\"tool_error\",\"reason\":\"owned tool reason\"}");
    defer reply.deinit();
    try std.testing.expectEqualStrings("owned tool reason", reply.value.failed.reason);
}

test "target plan adapter failure reason owns bytes and survives all refused allocations" {
    const gpa = std.testing.allocator;
    const text = try gpa.dupe(u8, "{\"protocol\":3,\"status\":\"tool_error\",\"reason\":\"owned tool reason\"}");
    defer gpa.free(text);
    const reply = try parseResponse(gpa, fixture_request, 4, text);
    defer reply.deinit();
    @memset(text, 'x');
    try std.testing.expectEqualStrings("owned tool reason", reply.value.failed.reason);
    try std.testing.checkAllAllocationFailures(gpa, failureAllocationCase, .{});
}
