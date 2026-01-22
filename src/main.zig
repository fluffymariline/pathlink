const std = @import("std");
const builtin = @import("builtin");
const opts = @import("opts");
var alloc: std.mem.Allocator = undefined;

fn find_prog() ![]const u8 {
    const cwd = std.fs.cwd();
    const exePath = try std.fs.selfExePathAlloc(alloc);
    defer alloc.free(exePath);
    const realDirPath = if (std.fs.path.isAbsolute(opts.prog_path)) try alloc.dupe(u8, opts.prog_path) else blk: {
        const exeDirPath = std.fs.path.dirname(exePath) orelse ".";
        const correctDirPath = try std.fs.path.join(alloc, &.{ exeDirPath, opts.prog_path });
        defer alloc.free(correctDirPath);
        break :blk try cwd.realpathAlloc(alloc, correctDirPath);
    };
    defer alloc.free(realDirPath);
    const statted = try cwd.statFile(realDirPath);
    switch (statted.kind) {
        .directory => {
            const exeBasename = std.fs.path.basename(exePath);
            const exts: []const []const u8 = comptime if (builtin.os.tag == .windows) &.{
                ".exe",
                ".js",
                ".cmd",
                ".bat",
                ".vbs",
                ".ps1",
            } else if (builtin.os.tag.isDarwin()) &.{
                ".app",
                ".sh",
                "",
            } else &.{
                ".sh",
                ".run",
                "",
            };
            var validExes: std.ArrayList([]const u8) = try .initCapacity(alloc, exts.len);
            defer validExes.deinit(alloc);
            defer for (validExes.items) |str| {
                alloc.free(str);
            };
            const exeStem = blk: {
                if (builtin.os.tag == .windows) {
                    const idx = std.mem.lastIndexOf(u8, exeBasename, ".") orelse break :blk exeBasename;
                    var replacements: std.AutoArrayHashMapUnmanaged(u8, u8) = try .init(alloc, &.{ 'E', 'X' }, &.{ 'e', 'x' });
                    defer replacements.deinit(alloc);
                    const exeText: []const u8 = "exe";
                    if (exeBasename.len != idx + exeText.len) {
                        break :blk exeBasename;
                    }
                    for (exeBasename[idx + 1 .. idx + 4], exeText) |chr, chkChr| {
                        const inChr = if (replacements.get(chr)) |v| v else chr;
                        if (inChr != chkChr) {
                            break :blk exeBasename;
                        }
                    }
                    break :blk exeBasename[0..idx];
                } else {
                    break :blk exeBasename;
                }
            };
            for (exts) |ext| {
                try validExes.append(alloc, try std.fmt.allocPrint(alloc, "{s}{s}", .{ exeStem, ext }));
            }
            var dir = try cwd.openDir(realDirPath, .{
                .access_sub_paths = true,
                .iterate = false,
                .no_follow = false,
            });
            defer dir.close();
            for (validExes.items) |exe| {
                dir.access(exe, .{}) catch continue;
                return try dir.realpathAlloc(alloc, exe);
            }
            return error.NotFound;
        },
        else => {
            return try alloc.dupe(u8, realDirPath);
        },
    }
}
var argv_modified: ?[][]const u8 = null;
var argv_last_allocated: usize = 0;
var curAction: []const u8 = "initializing";
var argv: ?[][:0]u8 = null;
pub fn main() u8 {
    var arena = std.heap.ArenaAllocator.init(std.heap.smp_allocator);
    defer arena.deinit();
    alloc = arena.allocator();
    defer if (argv_modified) |v| {
        defer alloc.free(v);
        defer for (v[0..argv_last_allocated]) |str| {
            alloc.free(str);
        };
    };
    return mainInner() catch |err| {
        std.log.err("Error occured when {s}: {s}", .{ curAction, @errorName(err) });
        if (argv) |v| {
            std.log.err("Argv: {} items, {d} processed.", .{ v.len, argv_last_allocated });
            for (argv_modified orelse undefined, v, 0..) |arg, arg_in, i| {
                if (i >= argv_last_allocated) {
                    std.log.err("argv[{d}]: '{s}' <Not processed>", .{ i, arg_in });
                } else {
                    std.log.err("argv[{d}]: '{s}'", .{ i, arg });
                }
            }
        } else {
            std.log.err("argv: <not retrieved>", .{});
        }
        return 255;
    };
}

fn mainInner() !u8 {
    curAction = "getting argv";
    argv = try std.process.argsAlloc(alloc);
    defer std.process.argsFree(alloc, argv.?);
    curAction = "allocating space for modified arg";
    argv_modified = try alloc.alloc([]const u8, argv.?.len);
    curAction = "finding program to execute";
    const prog = try find_prog();
    defer alloc.free(prog);
    curAction = "modifying first argv element to point to correct executable";
    argv_modified.?[0] = try alloc.dupe(u8, prog);
    argv_last_allocated += 1;
    curAction = "duplicating remaining argv elements";
    for (argv.?[1..], argv_modified.?[1..]) |in, *out| {
        out.* = try alloc.dupe(u8, in);
        argv_last_allocated += 1;
    }
    curAction = "launching process";
    var child = std.process.Child.init(@ptrCast(argv_modified.?), alloc);
    const term = try child.spawnAndWait();
    switch (term) {
        .Exited => |v| return v,
        else => return 255,
    }
}
