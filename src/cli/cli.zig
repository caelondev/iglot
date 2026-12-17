//! Copyright (C) 2026  caelondev
//!
//! This program is free software: you can redistribute it and/or modify
//! it under the terms of the GNU Affero General Public License as published
//! by the Free Software Foundation, either version 3 of the License, or
//! (at your option) any later version.
//!
//! This program is distributed in the hope that it will be useful,
//! but WITHOUT ANY WARRANTY; without even the implied warranty of
//! MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
//! GNU Affero General Public License for more details.
//!
//! You should have received a copy of the GNU Affero General Public License
//! along with this program.  If not, see <https://www.gnu.org/licenses/>.
//!
//! Command-line interface for iglot.
//!
//! Selects a subcommand from the first process argument, parses the rest of
//! the arguments against that command's flag spec (see `args.zig`), and
//! calls the command's handler with a shared `Context`.
//!
//! Commands are defined in the `commands` table, including their names,
//! descriptions, positional arguments, and supported flags.
//! Help messages are generated from these definitions.

const std = @import("std");
const InkDye = @import("inkdye");
const args = @import("args.zig");

pub const Context = struct {
    command: *const Command,
    parsed: args.Parsed,
    arena: *std.heap.ArenaAllocator,
    allocator: std.mem.Allocator,
    environ_map: *std.process.Environ.Map,
    io: std.Io,
};

pub const Handler = *const fn (*Context) anyerror!void;

pub const Command = struct {
    name: []const u8,
    summary: []const u8,
    positionals: []const u8 = "",
    flags: []const args.Flag = &.{},
    handler: Handler,
};

const global_flags = [_]args.Flag{
    .{ .long = "help", .short = 'h', .help = "show help for this command" },
};

pub const commands = [_]Command{
    .{
        .name = "version",
        .summary = "print the iglot version",
        .handler = &@import("version_command.zig").version,
    },
    .{
        .name = "run",
        .summary = "compile and run an iglot file",
        .positionals = "<file>",
        .flags = &.{
            .{ .long = "dump-ir", .help = "print the generated intermediate representation before running" },
            .{ .long = "dump-bytecode", .help = "print the generated Iglot bytecode before running" },
            .{ .long = "show-gc-cycle", .help = "displays how many garbage collector cycles ran during execution" },
        },
        .handler = &@import("run_command.zig").run,
    },
};

pub fn findCommand(name: []const u8) ?*const Command {
    for (&commands) |*c| {
        if (std.mem.eql(u8, c.name, name)) return c;
    }
    return null;
}

pub fn writeOverview(writer: *std.Io.Writer) !void {
    try writer.writeAll("usage: iglot <command> [options]\n\ncommands:\n");
    for (commands) |c| {
        try writer.print("  {s:<10}{s}\n", .{ c.name, c.summary });
    }
    try writer.writeAll("\nrun `iglot --help <command>` for the options of a command\n");
}

pub fn writeCommandHelp(writer: *std.Io.Writer, cmd: *const Command) !void {
    try writer.print("usage: iglot {s}", .{cmd.name});
    if (cmd.positionals.len > 0) try writer.print(" {s}", .{cmd.positionals});
    try writer.print(" [options]\n\n{s}\n\noptions:\n", .{cmd.summary});

    for (cmd.flags) |f| try writeFlag(writer, f);
    for (global_flags) |f| try writeFlag(writer, f);
}

fn writeFlag(writer: *std.Io.Writer, f: args.Flag) !void {
    var buf: [64]u8 = undefined;
    const value = if (f.takes_value) " <value>" else "";
    const label = if (f.short) |s|
        std.fmt.bufPrint(&buf, "-{c}, --{s}{s}", .{ s, f.long, value }) catch f.long
    else
        std.fmt.bufPrint(&buf, "    --{s}{s}", .{ f.long, value }) catch f.long;

    try writer.print("  {s:<24}{s}\n", .{ label, f.help });
}

/// entry point for the iglot command-line interface.
pub const IglotCLI = struct {
    // `args` is unused now, kept so the call in main doesn't change.
    // drop it (and from `init`) whenever you touch main next
    args: []const []const u8,
    argsIter: std.process.Args.Iterator,

    const Self = @This();

    pub fn init(raw_args: []const []const u8, argsIter: std.process.Args.Iterator) Self {
        return .{
            .args = raw_args,
            .argsIter = argsIter,
        };
    }

    pub fn run(
        self: *Self,
        arena: *std.heap.ArenaAllocator,
        allocator: std.mem.Allocator,
        io: std.Io,
        environ_map: *std.process.Environ.Map,
    ) !void {
        _ = self.argsIter.next(); // skip bin path

        var dye = InkDye.initRuntime(.{
            .environ_map = environ_map,
            .allocator = arena.allocator(),
        });
        defer dye.deinit();

        var stdout_writer = std.Io.File.stdout().writer(io, &.{});
        const out = &stdout_writer.interface;
        var stderr_writer = std.Io.File.stderr().writer(io, &.{});
        const err = &stderr_writer.interface;

        const e = try dye.red().bold().fmt("error", .{});

        // collect once, the parser wants lookahead for `--key value`
        var rest: std.ArrayList([]const u8) = .empty;
        while (self.argsIter.next()) |a| try rest.append(arena.allocator(), a);

        if (rest.items.len == 0) {
            try err.writeAll("usage: iglot <command> [options]\ntry: iglot --help\n");
            std.process.exit(1);
        }

        var name = rest.items[0];
        if (std.mem.eql(u8, name, "-h") or std.mem.eql(u8, name, "--help")) {
            try writeOverview(out);
            return;
        }
        if (std.mem.eql(u8, name, "-V") or std.mem.eql(u8, name, "--version")) name = "version";

        const cmd = findCommand(name) orelse {
            try err.print("{s}: unknown command \"{s}\"\n", .{ e, name });
            if (closest(name)) |s| try err.print("did you mean \"{s}\"?\n", .{s});
            std.process.exit(1);
        };

        const spec = try std.mem.concat(arena.allocator(), args.Flag, &.{ cmd.flags, &global_flags });

        var diag: args.Diagnostic = .{};
        const parsed = args.parse(arena.allocator(), spec, rest.items[1..], &diag) catch |parse_err| {
            switch (parse_err) {
                error.UnknownFlag => try err.print("{s}: unknown option \"{s}\"\n", .{ e, diag.arg }),
                error.MissingValue => try err.print("{s}: option \"{s}\" needs a value\n", .{ e, diag.arg }),
                error.UnexpectedValue => try err.print("{s}: option \"{s}\" does not take a value\n", .{ e, diag.arg }),
                error.OutOfMemory => return parse_err,
            }
            try err.print("try: iglot {s} --help\n", .{cmd.name});
            std.process.exit(1);
        };

        if (parsed.has("help")) {
            try writeCommandHelp(out, cmd);
            return;
        }

        var ctx: Context = .{
            .command = cmd,
            .parsed = parsed,
            .allocator = allocator,
            .arena = arena,
            .io = io,
            .environ_map = environ_map,
        };

        try cmd.handler(&ctx);
    }
};

/// returns the nearest command name within an edit distance of 2.
fn closest(name: []const u8) ?[]const u8 {
    var best: ?[]const u8 = null;
    var best_dist: usize = 3;
    for (commands) |c| {
        const d = editDistance(name, c.name);
        if (d < best_dist) {
            best_dist = d;
            best = c.name;
        }
    }
    return best;
}

fn editDistance(a: []const u8, b: []const u8) usize {
    const max = 32;
    if (a.len >= max or b.len >= max) return max;

    var prev: [max]usize = undefined;
    var cur: [max]usize = undefined;
    for (0..b.len + 1) |j| prev[j] = j;

    for (a, 0..) |ca, i| {
        cur[0] = i + 1;
        for (b, 0..) |cb, j| {
            const cost: usize = if (ca == cb) 0 else 1;
            cur[j + 1] = @min(@min(prev[j + 1] + 1, cur[j] + 1), prev[j] + cost);
        }
        prev = cur;
    }
    return prev[b.len];
}
