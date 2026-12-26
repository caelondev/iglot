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
const ir = @import("instruction.zig");
const BasicBlock = @import("basic_block.zig").BasicBlock;
const Function = @import("function.zig").Function;
const Module = @import("module.zig").Module;

pub fn printModule(writer: *std.Io.Writer, module: Module) !void {
    try printStructs(writer, module);
    try printGlobals(writer, module);
    for (module.functions.items, 0..) |function, i| {
        try printFunction(writer, function.*);
        if (i != module.functions.items.len)
            try writer.writeByte('\n');
    }
}

pub fn printStructs(writer: *std.Io.Writer, module: Module) !void {
    for (module.struct_descs.items, 0..) |desc, id| {
        try writer.print("struct ${d} {s} {{", .{ id, desc.name });
        for (desc.field_names, 0..) |name, i| {
            try writer.writeAll(if (i == 0) " " else ", ");
            try writer.writeAll(name);
        }
        if (desc.field_names.len > 0) try writer.writeAll(" ");
        try writer.writeAll("}\n");
    }
    if (module.struct_descs.items.len > 0) try writer.writeAll("\n");
}

pub fn printGlobals(writer: *std.Io.Writer, module: Module) !void {
    for (module.globals.items, 0..) |global, id| {
        try writer.print("global @{d} {s} : {f}\n", .{ id, global.name, global.sema_type });
    }
    if (module.globals.items.len > 0) try writer.writeAll("\n");
}

pub fn printFunction(writer: *std.Io.Writer, func: Function) !void {
    try writer.print("fn @{d} {s}(", .{ func.function_ref.id, func.function_name });
    for (func.params.items, 0..) |param, i| {
        if (i != 0) try writer.writeAll(", ");
        try writer.print("{s} :: {f}", .{ param.name, param.sema_type });
    }
    try writer.print(") {f} {{\n", .{func.ret_type});
    for (func.blocks.items) |block| {
        try printBlock(writer, block.*);
    }
    try writer.writeAll("}\n");
}

pub fn printBlock(writer: *std.Io.Writer, block: BasicBlock) !void {
    try writer.print("*{s} ({d}):\n", .{ block.name, block.id.id });
    for (block.instructions.items) |instr| {
        try writer.writeAll("    ");
        try printInstruction(writer, instr);
    }
}

pub fn printInstruction(writer: *std.Io.Writer, instr: ir.Instruction) !void {
    if (instr.result) |r| {
        try writer.print("[{d}] = ", .{r.id});
    }

    try writer.writeAll(@tagName(instr.op));

    switch (instr.data) {
        .none => try printOperandList(writer, instr.operands, " ", ", "),

        .constant => |c| {
            try writer.writeAll(" ");
            try printConstant(writer, c);
        },

        .branch_target => |b| try writer.print(" *{d}", .{b.id}),

        .builtin => |b| try writer.print(" '{d}", .{b}),

        .field_index => |idx| {
            try writer.print(" .{d}", .{idx});
            try printOperandList(writer, instr.operands, " ", ", ");
        },

        .index => |idx| {
            try writer.print(" #{d}", .{idx.id});
            try printOperandList(writer, instr.operands, " ", ", ");
        },

        .global => |g| {
            if (instr.operands.len > 0) {
                try writer.print(" @{d}, [{d}]", .{ g.id, instr.operands[0].id });
            } else {
                try writer.print(" @{d}", .{g.id});
            }
        },

        .cond_branch => |cb| {
            if (instr.operands.len > 0) {
                try writer.print(" [{d}], *{d}, *{d}", .{ instr.operands[0].id, cb.true_block.id, cb.false_block.id });
            } else {
                try writer.print(" *{d}, *{d}", .{ cb.true_block.id, cb.false_block.id });
            }
        },

        .call => |c| {
            try writer.print(" [{d}](", .{c.callee.id});
            try printOperandList(writer, instr.operands, "", ", ");
            try writer.writeAll(")");
        },

        .size => |s| {
            try writer.print(" #{d}", .{s});
        },

        .struct_desc => |d| {
            try writer.print(" ${d}(", .{d});
            try printOperandList(writer, instr.operands, "", ", ");
            try writer.writeAll(")");
        },
    }

    if (instr.sema_type) |ty| {
        try writer.print(" : {f}", .{ty});
    }

    try writer.writeAll("\n");
}

fn printOperandList(writer: *std.Io.Writer, operands: []const ir.VReg, first_sep: []const u8, sep: []const u8) !void {
    for (operands, 0..) |op, i| {
        try writer.writeAll(if (i == 0) first_sep else sep);
        try writer.print("[{d}]", .{op.id});
    }
}

fn printConstant(writer: *std.Io.Writer, c: ir.ConstantValue) !void {
    switch (c) {
        .int => |v| try writer.print("{d}", .{v}),
        .wideint => |v| try writer.print("{d}", .{v}),
        .float => |v| try writer.print("{d}", .{v}),
        .double => |v| try writer.print("{d}", .{v}),
        .string => |s| try writer.print("\"{s}\"", .{s}),
        .bool => |b| try writer.print("{}", .{b}),
        .func => |f| try writer.print("@fn {d}", .{f.id}),
        .char => |ch| try writer.print("'{f}'", .{std.zig.fmtChar(ch)}),
        .null => try writer.writeAll("null"),
    }
}
