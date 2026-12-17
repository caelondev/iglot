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
//! Argument parser for the Iglot CLI.
//!
//! Supports long and short flags, inline values, bundled short flags,
//! and positional arguments. A standalone `--` disables flag parsing.

const std = @import("std");

pub const Flag = struct {
    long: []const u8,
    short: ?u8 = null,
    takes_value: bool = false,
    help: []const u8 = "",
};

pub const ParseError = error{
    UnknownFlag,
    MissingValue,
    UnexpectedValue,
    OutOfMemory,
};

pub const Diagnostic = struct {
    arg: []const u8 = "",
};

pub const Parsed = struct {
    positionals: []const []const u8,
    values: std.StringHashMapUnmanaged(?[]const u8),

    pub fn has(self: Parsed, name: []const u8) bool {
        return self.values.contains(name);
    }

    pub fn get(self: Parsed, name: []const u8) ?[]const u8 {
        const v = self.values.get(name) orelse return null;
        return v;
    }

    pub fn deinit(self: *Parsed, allocator: std.mem.Allocator) void {
        allocator.free(self.positionals);
        self.values.deinit(allocator);
    }
};

pub fn parse(
    allocator: std.mem.Allocator,
    spec: []const Flag,
    args: []const []const u8,
    diag: ?*Diagnostic,
) ParseError!Parsed {
    var positionals: std.ArrayList([]const u8) = .empty;
    errdefer positionals.deinit(allocator);
    var values: std.StringHashMapUnmanaged(?[]const u8) = .empty;
    errdefer values.deinit(allocator);

    var only_positional = false;
    var i: usize = 0;

    while (i < args.len) : (i += 1) {
        const arg = args[i];

        if (only_positional or arg.len < 2 or arg[0] != '-') {
            try positionals.append(allocator, arg);
            continue;
        }

        if (std.mem.eql(u8, arg, "--")) {
            only_positional = true;
            continue;
        }

        if (std.mem.startsWith(u8, arg, "--")) {
            const body = arg[2..];
            const eq = std.mem.indexOfScalar(u8, body, '=');
            const name = if (eq) |e| body[0..e] else body;
            const inline_val: ?[]const u8 = if (eq) |e| body[e + 1 ..] else null;

            const flag = findLong(spec, name) orelse return fail(diag, error.UnknownFlag, arg);

            if (flag.takes_value) {
                if (inline_val) |v| {
                    try values.put(allocator, flag.long, v);
                } else {
                    if (i + 1 >= args.len) return fail(diag, error.MissingValue, arg);
                    i += 1;
                    try values.put(allocator, flag.long, args[i]);
                }
            } else {
                if (inline_val != null) return fail(diag, error.UnexpectedValue, arg);
                try values.put(allocator, flag.long, null);
            }
            continue;
        }

        // short cluster. -v, -vq, -o file, -ofile, -vo file
        var j: usize = 1;
        while (j < arg.len) : (j += 1) {
            const flag = findShort(spec, arg[j]) orelse return fail(diag, error.UnknownFlag, arg[j .. j + 1]);

            if (!flag.takes_value) {
                try values.put(allocator, flag.long, null);
                continue;
            }

            const rest = arg[j + 1 ..];
            if (rest.len > 0) {
                try values.put(allocator, flag.long, rest);
            } else {
                if (i + 1 >= args.len) return fail(diag, error.MissingValue, arg);
                i += 1;
                try values.put(allocator, flag.long, args[i]);
            }
            break;
        }
    }

    return .{
        .positionals = try positionals.toOwnedSlice(allocator),
        .values = values,
    };
}

fn fail(diag: ?*Diagnostic, err: ParseError, arg: []const u8) ParseError {
    if (diag) |d| d.arg = arg;
    return err;
}

fn findLong(spec: []const Flag, name: []const u8) ?Flag {
    for (spec) |f| if (std.mem.eql(u8, f.long, name)) return f;
    return null;
}

fn findShort(spec: []const Flag, c: u8) ?Flag {
    for (spec) |f| if (f.short) |s| if (s == c) return f;
    return null;
}
