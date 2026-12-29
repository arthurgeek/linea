const std = @import("std");
const builtin = @import("builtin");

/// No device or Vulkan loader is needed: only headers and the actual runtime
/// archive. The C harness includes gpu.c and substitutes its loader boundary.
/// Call with the build's native runtime flags and attach this step to test.
pub fn add(
    b: *std.Build,
    archive: std.Build.LazyPath,
    headers: []const u8,
    runtime_flags: []const []const u8,
    shader_directory: std.Build.LazyPath,
) *std.Build.Step {
    const step = b.step("test-gpu-runtime", "Check production GPU failures, lifetimes and single-carrier progress without hardware");
    const compile = b.addSystemCommand(&.{"cc"});
    compile.addArgs(runtime_flags);
    if (b.graph.host.result.os.tag == .macos)
        compile.addArg(b.fmt("-mmacosx-version-min={f}", .{b.graph.host.result.os.version_range.semver.min}));
    compile.addArgs(&.{ "-UNDEBUG", "-isystem", b.pathJoin(&.{ headers, "include" }) });
    compile.addPrefixedDirectoryArg("-I", shader_directory);
    compile.addFileArg(b.path("runtime/tests/gpu_fault/main.c"));
    for ([_][]const u8{
        "runtime/tests/gpu_fault/vulkan.inc",
        "runtime/gpu.c",
        "runtime/gpu.h",
        "runtime/gpu_metal.h",
        "runtime/gpu_metal_peak.h",
        "runtime/gpu_metal_finite.h",
        "runtime/profile.h",
        "runtime/park.h",
        "runtime/fiber.h",
        "runtime/loop.h",
        "runtime/task.h",
    }) |path| compile.addFileInput(b.path(path));
    compile.addFileArg(archive);
    compile.addArgs(&.{ "-lpthread", "-lm" });
    if (builtin.os.tag == .linux) compile.addArg("-ldl");
    compile.addArg("-o");
    const binary = compile.addOutputFileArg("gpu-runtime-faults");
    const run = std.Build.Step.Run.create(b, "run production GPU failure and carrier tests");
    run.addFileArg(binary);
    step.dependOn(&run.step);
    const scalar_collection = b.step("test-gpu-scalar-collection-runtime", "Check private scalar collection failure and retirement paths");
    const run_scalar_collection = std.Build.Step.Run.create(b, "check resident scalar collection lifetime");
    run_scalar_collection.addFileArg(binary);
    run_scalar_collection.addArg("--scalar-collection");
    scalar_collection.dependOn(&run_scalar_collection.step);
    const stress = b.step("test-gpu-reuse", "Stress production GPU resource reuse without hardware or fibers");
    const run_stress = std.Build.Step.Run.create(b, "run production GPU recording and worker reuse stress");
    run_stress.addFileArg(binary);
    run_stress.addArg("--reuse-stress");
    stress.dependOn(&run_stress.step);
    return step;
}
