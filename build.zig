const std = @import("std");

const platforms = [_]struct { name: []const u8, query: std.Target.Query }{
    .{ .name = "linux-x64", .query = .{ .cpu_arch = .x86_64, .os_tag = .linux, .abi = .none } },
    .{ .name = "linux-arm64", .query = .{ .cpu_arch = .aarch64, .os_tag = .linux, .abi = .none } },
    .{ .name = "darwin-x64", .query = .{ .cpu_arch = .x86_64, .os_tag = .macos } },
    .{ .name = "darwin-arm64", .query = .{ .cpu_arch = .aarch64, .os_tag = .macos } },
    .{ .name = "win32-x64", .query = .{ .cpu_arch = .x86_64, .os_tag = .windows } },
    .{ .name = "win32-arm64", .query = .{ .cpu_arch = .aarch64, .os_tag = .windows } },
};

pub fn build(b: *std.Build) void {
    const optimize = b.option(std.lang.Optimize, "optimize", "Optimization mode") orelse .safe;
    for (platforms) |platform| {
        const target = b.resolveTargetQuery(platform.query);
        const wide = platform.query.cpu_arch == .x86_64;
        const options = b.addOptions();
        options.addOption(bool, "wide", wide);
        const module = b.createModule(.{
            .root_source_file = b.path("src/napi.zig"),
            .target = target,
            .optimize = optimize,
            .strip = true,
        });
        module.addOptions("options", options);
        if (wide) {
            var query = platform.query;
            query.cpu_features_add = std.Target.x86.featureSet(&.{ .avx2, .bmi, .bmi2 });
            module.addObject(b.addObject(.{
                .name = "wide",
                .root_module = b.createModule(.{
                    .root_source_file = b.path("src/wide.zig"),
                    .target = b.resolveTargetQuery(query),
                    .optimize = optimize,
                    .strip = true,
                    .pic = true,
                }),
            }));
        }
        const library = b.addLibrary(.{ .name = "zinflate", .linkage = .dynamic, .root_module = module });
        library.linker_allow_shlib_undefined = true;
        const install = b.addInstallFileWithDir(library.getEmittedBin(), .prefix, b.fmt("{s}.node", .{platform.name}));
        b.getInstallStep().dependOn(&install.step);
    }

    const guard = b.step("guard", "Decode damaged streams between forbidden memory pages");
    const variants = [_]std.Target.Query{ .{ .cpu_model = .baseline }, .{} };
    for (variants) |query| {
        const target = b.resolveTargetQuery(query);
        const program = b.addExecutable(.{ .name = "guard", .root_module = b.createModule(.{
            .root_source_file = b.path("test/guard.zig"),
            .target = target,
            .optimize = optimize,
            .link_libc = true,
        }) });
        program.root_module.addAnonymousImport("inflate", .{ .root_source_file = b.path("src/inflate.zig"), .target = target, .optimize = optimize });
        const execution = b.addRunArtifact(program);
        execution.has_side_effects = true;
        execution.addPassthruArgs();
        guard.dependOn(&execution.step);
    }
}
