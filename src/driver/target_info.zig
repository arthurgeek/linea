//! Target facts read only from a fixed probe compiled by the production CC.
//! There is no host-architecture detector or guessed default CPU here.
const std = @import("std");

pub const TargetInfo = struct {
    storage: []u8,
    triple: []const u8,
    layout: []const u8,
    cpu: ?[]const u8,
    features: ?[]const u8,

    pub fn parse(gpa: std.mem.Allocator, text: []const u8) !TargetInfo {
        const storage = try gpa.dupe(u8, text);
        errdefer gpa.free(storage);
        var triple: ?[]const u8 = null;
        var layout: ?[]const u8 = null;
        var group: ?[]const u8 = null;
        var found = false;
        var lines = std.mem.splitScalar(u8, storage, '\n');
        while (lines.next()) |raw| {
            const line = std.mem.trim(u8, raw, " \t\r");
            if (std.mem.startsWith(u8, line, "target triple = ")) {
                if (triple != null) return error.InvalidTargetProbe;
                triple = try quotedWhole(line[16..]);
            } else if (std.mem.startsWith(u8, line, "target datalayout = ")) {
                if (layout != null) return error.InvalidTargetProbe;
                layout = try quotedWhole(line[20..]);
            } else if (std.mem.startsWith(u8, line, "define ")) {
                const at = std.mem.indexOf(u8, line, " @__linea_target_probe()") orelse continue;
                if (found) return error.InvalidTargetProbe;
                found = true;
                const tail = line[at + " @__linea_target_probe()".len ..];
                if (std.mem.indexOfScalar(u8, tail, '#')) |hash| {
                    var end = hash + 1;
                    while (end < tail.len and std.ascii.isDigit(tail[end])) : (end += 1) {}
                    if (end == hash + 1) return error.InvalidTargetProbe;
                    group = tail[hash + 1 .. end];
                }
            }
        }
        if (!found or triple == null or layout == null) return error.InvalidTargetProbe;
        var cpu: ?[]const u8 = null;
        var features: ?[]const u8 = null;
        if (group) |wanted| {
            var seen = false;
            lines.reset();
            while (lines.next()) |raw| {
                const line = std.mem.trim(u8, raw, " \t\r");
                if (!std.mem.startsWith(u8, line, "attributes #")) continue;
                const tail = line[12..];
                var end: usize = 0;
                while (end < tail.len and std.ascii.isDigit(tail[end])) : (end += 1) {}
                if (!std.mem.eql(u8, tail[0..end], wanted)) continue;
                if (seen) return error.InvalidTargetProbe;
                seen = true;
                var attrs = std.mem.trim(u8, tail[end..], " \t");
                if (!std.mem.startsWith(u8, attrs, "= {") or !std.mem.endsWith(u8, attrs, "}")) return error.InvalidTargetProbe;
                attrs = attrs[3 .. attrs.len - 1];
                while (attrs.len != 0) {
                    attrs = std.mem.trimStart(u8, attrs, " \t");
                    if (attrs.len == 0) break;
                    if (attrs[0] != '"') {
                        const space = std.mem.indexOfAny(u8, attrs, " \t") orelse attrs.len;
                        attrs = attrs[space..];
                        continue;
                    }
                    const name = try takeQuoted(&attrs);
                    attrs = std.mem.trimStart(u8, attrs, " \t");
                    if (attrs.len == 0 or attrs[0] != '=') continue;
                    attrs = std.mem.trimStart(u8, attrs[1..], " \t");
                    const value = try takeQuoted(&attrs);
                    if (std.mem.eql(u8, name, "target-cpu")) {
                        if (cpu != null) return error.InvalidTargetProbe;
                        cpu = value;
                    } else if (std.mem.eql(u8, name, "target-features")) {
                        if (features != null) return error.InvalidTargetProbe;
                        features = value;
                    }
                }
            }
            if (!seen) return error.InvalidTargetProbe;
        }
        return .{ .storage = storage, .triple = triple.?, .layout = layout.?, .cpu = cpu, .features = features };
    }

    pub fn cacheKey(self: TargetInfo) u64 {
        var hash: std.hash.Wyhash = .init(0);
        for ([_]?[]const u8{ self.triple, self.layout, self.cpu, self.features }) |field| {
            const present: u8 = @intFromBool(field != null);
            hash.update(std.mem.asBytes(&present));
            if (field) |value| {
                const length: u64 = value.len;
                hash.update(std.mem.asBytes(&length));
                hash.update(value);
            }
        }
        return hash.final();
    }

    pub fn deinit(self: TargetInfo, gpa: std.mem.Allocator) void {
        gpa.free(self.storage);
    }
};

fn takeQuoted(tail: *[]const u8) error{InvalidTargetProbe}![]const u8 {
    if (tail.len == 0 or tail.*[0] != '"') return error.InvalidTargetProbe;
    const end = std.mem.indexOfScalarPos(u8, tail.*, 1, '"') orelse return error.InvalidTargetProbe;
    const value = tail.*[1..end];
    if (std.mem.indexOfAny(u8, value, "\\\n\r") != null) return error.InvalidTargetProbe;
    tail.* = tail.*[end + 1 ..];
    return value;
}

fn quotedWhole(text: []const u8) error{InvalidTargetProbe}![]const u8 {
    var tail = text;
    const value = try takeQuoted(&tail);
    if (value.len == 0 or std.mem.trim(u8, tail, " \t").len != 0) return error.InvalidTargetProbe;
    return value;
}

test "target facts use only the known CC probe and own retained text" {
    const source =
        \\target datalayout = "e-m:o-i64:64"
        \\target triple = "aarch64-unknown-linux-gnu"
        \\define void @unrelated() #1 { ret void }
        \\define void @__linea_target_probe() #0 { ret void }
        \\attributes #1 = { "target-cpu"="forged" "target-features"="+wrong" }
        \\attributes #0 = { nounwind "target-cpu"="generic" "target-features"="+neon,+fp-armv8" }
    ;
    const input = try std.testing.allocator.dupe(u8, source);
    defer std.testing.allocator.free(input);
    const info = try TargetInfo.parse(std.testing.allocator, input);
    defer info.deinit(std.testing.allocator);
    @memset(input, 'x');
    try std.testing.expectEqualStrings("aarch64-unknown-linux-gnu", info.triple);
    try std.testing.expectEqualStrings("e-m:o-i64:64", info.layout);
    try std.testing.expectEqualStrings("generic", info.cpu.?);
    try std.testing.expectEqualStrings("+neon,+fp-armv8", info.features.?);
}

test "missing optional target facts stay absent and malformed probes refuse" {
    const minimal =
        \\target datalayout = "e"
        \\target triple = "riscv64-unknown-linux-gnu"
        \\define void @__linea_target_probe() { ret void }
    ;
    const info = try TargetInfo.parse(std.testing.allocator, minimal);
    defer info.deinit(std.testing.allocator);
    try std.testing.expect(info.cpu == null and info.features == null);
    try std.testing.expectError(error.InvalidTargetProbe, TargetInfo.parse(std.testing.allocator, "target triple = \"forged\""));
    try std.testing.expectError(error.InvalidTargetProbe, TargetInfo.parse(std.testing.allocator, minimal ++ "\ntarget triple = \"second\""));
}

fn failureProbe(gpa: std.mem.Allocator) !void {
    const valid =
        \\target datalayout = "e"
        \\target triple = "aarch64-unknown-linux-gnu"
        \\define void @__linea_target_probe() #0 { ret void }
        \\attributes #0 = { "target-cpu"="generic" }
    ;
    const target = try TargetInfo.parse(gpa, valid);
    defer target.deinit(gpa);
    try std.testing.expectEqualStrings("generic", target.cpu.?);
    if (TargetInfo.parse(gpa, valid ++ "\ntarget datalayout = \"duplicate\"")) |unexpected| {
        unexpected.deinit(gpa);
        return error.AcceptedMalformedTarget;
    } else |err| switch (err) {
        error.InvalidTargetProbe => {},
        else => return err,
    }
}

test "CC target ownership releases successful malformed and allocation-refused results" {
    try std.testing.checkAllAllocationFailures(std.testing.allocator, failureProbe, .{});
}
