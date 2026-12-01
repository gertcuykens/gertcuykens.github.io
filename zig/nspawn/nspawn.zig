const std = @import("std");

pub fn main(init: std.process.Init) !void {
    const allocator = init.arena.allocator();
    const io = init.io;
    const args = try init.minimal.args.toSlice(allocator);
    // const envp = init.minimal.environ.block.slice.ptr;
    const envp = [_:null]?[*:0]const u8{
        "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin",
        "TERM=xterm-256color",
        "LANG=C.UTF-8",
        // "HOME=/var/lib/odoo",
        // "USER=odoo",
        // "SHELL=/bin/bash",
    };

    if (std.os.linux.setgid(0) != 0) return error.SetgidFailed;
    if (std.os.linux.setuid(0) != 0) return error.SetuidFailed;

    if (args.len == 3) {
        return nspawn(args[1], args[2], &envp);
    }

    if (args.len == 2) {
        return nsenter(allocator, io, args[1], &envp);
    }

    std.log.err("Usage: {s} <machine-name> [<module>]\n", .{args[0]});
    return error.MissingArgument;
}

pub fn nspawn(machine: []const u8, module: []const u8, envp: [*:null]const ?[*:0]const u8) !void {
    var machine_buf: [256]u8 = undefined;
    var module_buf: [256]u8 = undefined;
    const machine_arg = try std.fmt.bufPrintSentinel(&machine_buf, "--machine={s}", .{machine}, 0);
    const module_arg = try std.fmt.bufPrintSentinel(&module_buf, "{s}", .{module}, 0);
    const cmd_argv = [_][:0]const u8{
        "/usr/bin/systemd-nspawn",
        machine_arg,
        "--user=odoo",
        "/usr/bin/odoo",
        "-c",
        "/etc/odoo/odoo.conf",
        "-u",
        module_arg,
        "--no-http",
        "--workers=0",
        "--stop-after-init",
    };

    // Convert slices to C-compatible null-terminated pointer array
    var argv_ptrs: [cmd_argv.len:null]?[*:0]const u8 = undefined;
    for (cmd_argv, 0..) |arg, i| {
        argv_ptrs[i] = arg.ptr;
    }
    argv_ptrs[cmd_argv.len] = null;

    const rc = std.os.linux.execve(cmd_argv[0].ptr, &argv_ptrs, envp);

    std.log.err("Execution failed with errno: {}\n", .{std.os.linux.errno(rc)});
    return error.ExecutionFailed;
}

pub fn nsenter(allocator: std.mem.Allocator, io: std.Io, machine: []const u8, envp: [*:null]const ?[*:0]const u8) !void {

    // 1. Run `machinectl` to get the Leader PID
    const res = try std.process.run(allocator, io, .{
        .argv = &[_][]const u8{
            "/usr/bin/machinectl",
            "show",
            machine,
            "-p",
            "Leader",
            "--value",
        },
    });

    // Ensure the command succeeded
    if (res.term != .exited or res.term.exited != 0) {
        std.debug.print("machinectl failed: {s}\n", .{res.stderr});
        return error.MachinectlFailed;
    }

    // 2. Trim trailing newline and dupe as null-terminated ([:0]u8)
    const trimmed_pid = std.mem.trim(u8, res.stdout, "\r\n");
    const pid_z = try allocator.dupeSentinel(u8, trimmed_pid, 0);
    defer allocator.free(pid_z);

    // 3. Build the null-terminated argument list for execve
    const cmd_argv = [_][:0]const u8{
        "/usr/bin/nsenter",
        "-t",
        pid_z,
        "-a",
        "-S",
        "1000",
        "-G",
        "1000",
        // "--wd=/var/lib/odoo",
    };

    // Convert slices to C-compatible null-terminated pointer array
    var argv_ptrs: [cmd_argv.len:null]?[*:0]const u8 = undefined;
    for (cmd_argv, 0..) |arg, i| {
        argv_ptrs[i] = arg.ptr;
    }
    argv_ptrs[cmd_argv.len] = null;

    // 4. Execute
    const rc = std.os.linux.execve(cmd_argv[0].ptr, &argv_ptrs, envp);

    // execve only returns if an error occurred
    std.log.err("Execution failed with errno: {}\n", .{std.os.linux.errno(rc)});
    return error.ExecveFailed;
}

// extern var environ: [*:null]?[*:0]const u8;
// extern fn prctl(option: c_int, arg2: c_ulong, arg3: c_ulong, arg4: c_ulong, arg5: c_ulong) c_int;
// extern fn setuid(uid: std.os.linux.uid_t) c_int;
// extern fn setgid(gid: std.os.linux.gid_t) c_int;

// const PR_SET_KEEPCAPS = 8;
// const PR_CAP_AMBIENT = 47;
// const PR_CAP_AMB_RAISE = 2;
// const CAP_SYS_ADMIN = 21;
// const CAP_NET_ADMIN = 12;

// const PR_SET_KEEPCAPS = 8;
// const PR_CAP_AMB_RAISE = 43;
// const CAP_SYS_ADMIN = 21;
// const CAP_NET_ADMIN = 12;

// _ = prctl(PR_SET_KEEPCAPS, 1, 0, 0, 0);
// _ = std.c.setgid(0);
// _ = std.c.setuid(0);
// _ = prctl(47, PR_CAP_AMB_RAISE, CAP_SYS_ADMIN, 0, 0);
// _ = prctl(47, PR_CAP_AMB_RAISE, CAP_NET_ADMIN, 0, 0);
// _ = std.c.execve(cmd_argv[0].ptr, &argv_ptrs, @ptrCast(std.c.environ));

// ------------------------------------------------------------------------- //
// const PR_SET_KEEPCAPS: c_int = 8;
// const PR_CAP_AMBIENT: c_int = 47;
// const PR_CAP_AMB_RAISE: c_ulong = 2;
// const CAP_SYS_ADMIN: c_ulong = 21;
// const CAP_NET_ADMIN: c_ulong = 12;
// const zero: c_ulong = 0;
// const one: c_ulong = 1;

// _ = std.os.linux.prctl(PR_SET_KEEPCAPS, one, zero, zero, zero);
// _ = std.os.linux.setgid(0);
// _ = std.os.linux.setuid(0);
// _ = std.os.linux.prctl(PR_CAP_AMBIENT, PR_CAP_AMB_RAISE, CAP_SYS_ADMIN, zero, zero);
// _ = std.os.linux.prctl(PR_CAP_AMBIENT, PR_CAP_AMB_RAISE, CAP_NET_ADMIN, zero, zero);

// setcap cap_sys_admin,cap_net_admin+eip /usr/local/bin/nspawn
// getcap /usr/local/bin/nspawn
