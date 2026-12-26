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

const std = @import("std");
const InkDye = @import("inkdye");
const Module = @import("../bytecode/module.zig").Module;
const Location = @import("../bytecode/module.zig").Location;
const render = @import("../diagnostics/render_diagnostics.zig");
const vm = @import("vm.zig");

const CallFrame = vm.CallFrame;
const IglotRuntimeError = vm.IglotRuntimeError;

pub const ErrorClass = enum { runtime, setup, internal, bug };

pub const Payload = union(enum) {
    none,
    index: struct { index: i128, len: usize },
    char: u21,
};

pub fn report(
    w: *std.Io.Writer,
    dye: *InkDye.RuntimeChameleon,
    allocator: std.mem.Allocator,
    module: *const Module,
    frames: []const CallFrame,
    payload: Payload,
    err: IglotRuntimeError,
) !void {
    try w.writeAll("\n");

    const kind = classify(err);

    const label = switch (kind) {
        .runtime => "runtime error",
        .setup => "setup error",
        .internal => "internal error",
        .bug => "internal vm error",
    };

    try w.print("{s}[{s}] {s} ", .{
        try dye.red().bold().fmt("{s}", .{label}),
        @errorName(err),
        try dye.gray().bold().fmt("::", .{}),
    });

    switch (payload) {
        .none => try w.print("{s}\n", .{describeError(err)}),
        .index => |p| try w.print(
            "index {d} is out of bounds for array of length {d}\n",
            .{ p.index, p.len },
        ),
        .char => |p| try w.print(
            "char '{u}' (U+{X:0>4}) doesn't fit in one byte\n",
            .{ p, p },
        ),
    }

    if (frames.len > 0) {
        var error_file: ?u32 = null;

        if (locAt(module, frames[frames.len - 1])) |loc| {
            error_file = loc.file;
            const file = module.fileById(loc.file).?;
            try render.writeLocation(w, dye, file.path, loc.span);
            try w.writeAll("\n");
            try render.renderSnippet(w, allocator, dye, file.source, loc.span);
        }

        var name_w: usize = 0;
        var loc_w: usize = 0;
        var pc_w: usize = 0;
        for (frames) |f| {
            name_w = @max(name_w, funcWidth(funcParts(module, f.id)));
            pc_w = @max(pc_w, std.fmt.count("{d}", .{f.pc -| 1}));
            if (locAt(module, f)) |l| {
                loc_w = @max(loc_w, std.fmt.count("{d}:{d}", .{ l.span.line_start, l.span.column_start }));
            }
        }
        const num_w = 1 + std.fmt.count("{d}", .{frames.len - 1});

        try w.print("\n{s} {s} most recent call first\n", .{
            try dye.cyan().bold().fmt("trace", .{}),
            try dye.gray().bold().fmt("::", .{}),
        });

        var n: usize = 0;
        var i = frames.len;
        while (i > 0) : (i -= 1) {
            const f = frames[i - 1];
            const pc = f.pc -| 1;
            const parts = funcParts(module, f.id);

            const num_len = std.fmt.count("#{d}", .{n});
            try w.writeAll("  ");
            if (n == 0) {
                try w.writeAll(try dye.red().bold().fmt("#{d}", .{n}));
            } else {
                try w.writeAll(try dye.gray().fmt("#{d}", .{n}));
            }
            try w.splatByteAll(' ', num_w - num_len + 2);

            try writeFuncName(w, dye, parts);
            try w.splatByteAll(' ', name_w - funcWidth(parts) + 2);

            const l = locAt(module, f);
            if (l) |loc| {
                const text_len = std.fmt.count("{d}:{d}", .{ loc.span.line_start, loc.span.column_start });
                try w.writeAll(try dye.cyan().fmt("{d}:{d}", .{ loc.span.line_start, loc.span.column_start }));
                try w.splatByteAll(' ', loc_w - text_len);
            } else {
                try w.splatByteAll(' ', loc_w);
            }
            try w.writeAll("  ");

            try w.writeAll(try dye.gray().fmt("pc={d}", .{pc}));
            try w.splatByteAll(' ', pc_w - std.fmt.count("{d}", .{pc}));
            try w.writeAll("  ");

            if (n == 0) {
                try w.writeAll(try dye.red().bold().fmt("{s}", .{opName(f.code[pc].op)}));
            } else {
                try w.writeAll(try dye.gray().fmt("{s}", .{opName(f.code[pc].op)}));
            }

            if (l) |loc| {
                if (error_file == null or error_file.? != loc.file) {
                    const file = module.fileById(loc.file).?;
                    try w.print("  {s}", .{try dye.gray().fmt("{s}", .{file.path})});
                }
            }

            try w.writeByte('\n');
            n += 1;
        }
    }

    if (kind == .bug) {
        try w.print("\n{s}\n", .{try dye.yellow().bold().fmt(
            "this is a bug in the vm, not in your program. please report it.",
            .{},
        )});
    }
}

fn opName(op: anytype) []const u8 {
    const name = @tagName(op);
    return if (std.mem.startsWith(u8, name, "ig_")) name["ig_".len..] else name;
}

fn locAt(module: *const Module, f: CallFrame) ?Location {
    const locs = module.functions.items[f.id].locs.items;
    const pc = f.pc -| 1;
    if (pc >= locs.len) return null;
    const l = locs[pc];
    if (l.span.line_start == 0 or module.fileById(l.file) == null) return null;
    return l;
}

pub fn classify(err: IglotRuntimeError) ErrorClass {
    return switch (err) {
        error.NullUnwrap,
        error.DivisionByZero,
        error.IntegerOverflow,
        error.IndexOutOfBounds,
        error.CharNotByte,
        error.InvalidUtf8,
        error.InvalidChar,
        => .runtime,

        error.NoEntryPoint,
        error.InvalidEntryReturnType,
        => .setup,

        error.OutOfMemory,
        error.WriteFailed,
        error.ReadFailed,
        error.EndOfStream,
        => .internal,

        error.NoCallFrame,
        error.UnimplementedOpcode,
        error.DanglingRef,
        => .bug,
    };
}

const Demangled = struct {
    module_id: ?u32,
    name: []const u8,
    /// raw tail of a generic instance, e.g. "int$arr3_int". null for normal fns
    type_args: ?[]const u8 = null,
};

const mangle_prefix = "iglot_m";

fn demangle(raw: []const u8) Demangled {
    var out: Demangled = .{ .module_id = null, .name = raw };
    if (!std.mem.startsWith(u8, raw, mangle_prefix)) return out;

    const after = raw[mangle_prefix.len..];
    const sep = std.mem.indexOf(u8, after, "__") orelse return out;
    out.module_id = std.fmt.parseInt(u32, after[0..sep], 10) catch return out;

    const rest = after[sep + 2 ..];
    if (std.mem.indexOfScalar(u8, rest, '$')) |i| {
        out.name = rest[0..i];
        out.type_args = rest[i + 1 ..];
    } else {
        out.name = rest;
    }
    return out;
}

/// `div` or `div[int, arr3_int]`
fn writeDemangled(w: *std.Io.Writer, d: Demangled) !void {
    try w.writeAll(d.name);
    const ta = d.type_args orelse return;
    try w.writeAll("[");
    var it = std.mem.splitScalar(u8, ta, '$');
    var first = true;
    while (it.next()) |arg| {
        if (!first) try w.writeAll(", ");
        first = false;
        try w.writeAll(arg);
    }
    try w.writeAll("]");
}

const FuncParts = struct {
    /// module name, empty unless the program has more than one file
    qualifier: []const u8,
    name: []const u8,
    is_init: bool,
};

fn funcParts(module: *const Module, func_id: u32) FuncParts {
    if (module.init_fn) |init_id| {
        if (init_id == func_id) return .{ .qualifier = "", .name = "<init>", .is_init = true };
    }

    const d = demangle(module.functions.items[func_id].name);

    var qualifier: []const u8 = "";
    if (module.files.items.len > 1) {
        if (d.module_id) |mid| {
            if (module.fileById(mid)) |file| qualifier = file.name;
        }
    }
    return .{ .qualifier = qualifier, .name = d.name, .is_init = false };
}

/// visible width of a function name, used for column padding
fn funcWidth(p: FuncParts) usize {
    return p.name.len + if (p.qualifier.len > 0) p.qualifier.len + 1 else 0;
}

fn writeFuncName(w: *std.Io.Writer, dye: *InkDye.RuntimeChameleon, p: FuncParts) !void {
    if (p.is_init) {
        try w.writeAll(try dye.gray().fmt("{s}", .{p.name}));
        return;
    }
    if (p.qualifier.len > 0) try w.writeAll(try dye.gray().fmt("{s}.", .{p.qualifier}));
    try w.writeAll(try dye.bold().fmt("{s}", .{p.name}));
}

pub fn exitCode(err: IglotRuntimeError) u8 {
    return switch (classify(err)) {
        .runtime => 70,
        .setup => 66,
        .internal, .bug => 71,
    };
}

fn describeError(err: IglotRuntimeError) []const u8 {
    return switch (err) {
        error.NullUnwrap => "tried to unwrap a null value",
        error.DivisionByZero => "division by zero",
        error.IntegerOverflow => "integer overflow",
        error.IndexOutOfBounds => "index out of bounds",
        error.CharNotByte => "the container can only hold a single byte of data",
        error.InvalidUtf8 => "string is not valid utf-8",
        error.InvalidChar => "result is not a valid unicode codepoint",

        error.NoEntryPoint => "no entry point, the module has no `main`",
        error.InvalidEntryReturnType => "`main` must return void",

        error.OutOfMemory => "the vm ran out of memory",
        error.EndOfStream => "input ended before the vm could read what it needed",
        error.WriteFailed => "failed to write to the output stream",
        error.ReadFailed => "failed to read from the input stream",

        error.NoCallFrame => "the vm tried to run with an empty call stack",
        error.UnimplementedOpcode => "the vm hit an opcode it has no handler for",
        error.DanglingRef => "the garbage collector found a reference to a freed object",
    };
}
