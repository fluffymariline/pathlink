const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    var prog_path = b.option([]const u8, "program", "The path to the program, or a directory to run a program with the current executable's stem inside. [Default: '.'']") orelse ".";
    const outname_maybe = b.option([]const u8, "outname", "Override for the stem of the output executable's name.");

    if (prog_path.len == 0) prog_path = ".";

    const options = b.addOptions();
    options.addOption([]const u8, "prog_path", prog_path);
    const prog_path_basename = std.fs.path.basename(prog_path);
    const default_out_name = if (target.result.os.tag == .windows) std.fs.path.stem(prog_path) else prog_path_basename;
    var is_dir: bool = false;
    if (std.mem.eql(u8, prog_path_basename, ".") or std.mem.eql(u8, prog_path_basename, "..") or std.mem.eql(u8, prog_path_basename, "")) {
        is_dir = true;
    } else if (prog_path[prog_path.len - 1] == std.fs.path.delimiter_posix or (target.result.os.tag == .windows and prog_path[prog_path.len - 1] == std.fs.path.delimiter_windows)) {
        is_dir = true;
    }
    const outname = if (outname_maybe) |name| name else if (is_dir) "wrapper" else default_out_name;

    options.addOption(bool, "is_dir", is_dir);

    const exe = b.addExecutable(.{
        .name = outname,
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "opts", .module = options.createModule() },
            },
        }),
    });
    b.installArtifact(exe);

    const run_step = b.step("run", "Run the app");

    const run_cmd = b.addRunArtifact(exe);
    run_step.dependOn(&run_cmd.step);

    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });

    const run_exe_tests = b.addRunArtifact(exe_tests);

    const test_step = b.step("test", "Run tests");
    test_step.dependOn(&run_exe_tests.step);
}
