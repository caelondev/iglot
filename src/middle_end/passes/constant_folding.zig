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
const inst = @import("../ir/instruction.zig");
const Function = @import("../ir/function.zig").Function;

const Const = union(enum) {
    int: i64,
    wide: i128,
    float: f32,
    double: f64,
    boolean: bool,
};

const Category = enum { arith, cmp, logic };

fn category(op: inst.Opcode) ?Category {
    return switch (op) {
        .add, .sub, .mul, .div => .arith,
        .cmp_eq, .cmp_ne, .cmp_lt, .cmp_le, .cmp_gt, .cmp_ge => .cmp,
        .@"and", .@"or", .not => .logic,
        else => null,
    };
}

pub fn run(allocator: std.mem.Allocator, f: *Function, did_change: *bool) !void {
    for (f.blocks.items) |b| {
        var known: std.AutoHashMapUnmanaged(inst.VReg, Const) = .empty;
        defer known.deinit(allocator);

        for (b.instructions.items) |*ins| {
            if (try recordConst(allocator, &known, ins)) continue;

            if (foldInstruction(&known, ins)) |c| {
                const dest = ins.result.?;
                rewrite(ins, c);
                try known.put(allocator, dest, c);
                did_change.* = true;
            } else if (ins.result) |r| {
                _ = known.remove(r);
            }
        }
    }
}

fn recordConst(allocator: std.mem.Allocator, known: *std.AutoHashMapUnmanaged(inst.VReg, Const), ins: *const inst.Instruction) !bool {
    const c: Const = switch (ins.op) {
        .const_int => .{ .int = ins.data.constant.int },
        .const_wideint => .{ .wide = ins.data.constant.wideint },
        .const_float => .{ .float = ins.data.constant.float },
        .const_double => .{ .double = ins.data.constant.double },
        .const_bool => switch (ins.data.constant) {
            .bool => |v| .{ .boolean = v },
            else => return false,
        },
        else => return false,
    };
    try known.put(allocator, ins.result.?, c);
    return true;
}

fn foldInstruction(known: *const std.AutoHashMapUnmanaged(inst.VReg, Const), ins: *const inst.Instruction) ?Const {
    const cat = category(ins.op) orelse return null;
    if (ins.result == null) return null;

    // unary
    if (ins.op == .not) {
        if (ins.operands.len != 1) return null;
        const x = known.get(ins.operands[0]) orelse return null;
        return switch (x) {
            .boolean => |v| .{ .boolean = !v },
            else => null,
        };
    }

    if (ins.operands.len != 2) return null;
    const x = known.get(ins.operands[0]) orelse return null;
    const y = known.get(ins.operands[1]) orelse return null;
    if (std.meta.activeTag(x) != std.meta.activeTag(y)) return null;

    return switch (x) {
        .int => |a| foldNumeric(i64, cat, ins.op, a, y.int),
        .wide => |a| foldNumeric(i128, cat, ins.op, a, y.wide),
        .float => |a| foldNumeric(f32, cat, ins.op, a, y.float),
        .double => |a| foldNumeric(f64, cat, ins.op, a, y.double),
        .boolean => |a| foldBool(cat, ins.op, a, y.boolean),
    };
}

fn wrap(comptime T: type, v: T) Const {
    return switch (T) {
        i64 => .{ .int = v },
        i128 => .{ .wide = v },
        f32 => .{ .float = v },
        f64 => .{ .double = v },
        else => @compileError("no Const for " ++ @typeName(T)),
    };
}

fn foldNumeric(comptime T: type, cat: Category, op: inst.Opcode, a: T, b: T) ?Const {
    return switch (cat) {
        .arith => foldArith(T, op, a, b),
        .cmp => foldCmp(T, op, a, b),
        .logic => null,
    };
}

fn foldArith(comptime T: type, op: inst.Opcode, a: T, b: T) ?Const {
    if (@typeInfo(T) == .int) {
        const r = switch (op) {
            .add => @addWithOverflow(a, b),
            .sub => @subWithOverflow(a, b),
            .mul => @mulWithOverflow(a, b),
            .div => {
                if (b == 0) return null;
                if (a == std.math.minInt(T) and b == -1) return null;
                return wrap(T, @divTrunc(a, b));
            },
            else => return null,
        };
        if (r[1] != 0) return null; // vm traps here, leave it
        return wrap(T, r[0]);
    }

    // floats don't trap, ieee does the right thing (inf, nan)
    return switch (op) {
        .add => wrap(T, a + b),
        .sub => wrap(T, a - b),
        .mul => wrap(T, a * b),
        .div => wrap(T, a / b),
        else => null,
    };
}

fn foldCmp(comptime T: type, op: inst.Opcode, a: T, b: T) ?Const {
    const r = switch (op) {
        .cmp_eq => a == b,
        .cmp_ne => a != b,
        .cmp_lt => a < b,
        .cmp_le => a <= b,
        .cmp_gt => a > b,
        .cmp_ge => a >= b,
        else => return null,
    };
    return .{ .boolean = r };
}

fn foldBool(cat: Category, op: inst.Opcode, a: bool, b: bool) ?Const {
    return switch (cat) {
        .logic => switch (op) {
            .@"and" => .{ .boolean = a and b },
            .@"or" => .{ .boolean = a or b },
            else => null,
        },
        .cmp => switch (op) {
            .cmp_eq => .{ .boolean = a == b },
            .cmp_ne => .{ .boolean = a != b },
            else => null,
        },
        .arith => null,
    };
}

fn rewrite(ins: *inst.Instruction, c: Const) void {
    ins.operands = &.{};
    switch (c) {
        .int => |v| {
            ins.op = .const_int;
            ins.data = .{ .constant = .{ .int = v } };
        },
        .wide => |v| {
            ins.op = .const_wideint;
            ins.data = .{ .constant = .{ .wideint = v } };
        },
        .float => |v| {
            ins.op = .const_float;
            ins.data = .{ .constant = .{ .float = v } };
        },
        .double => |v| {
            ins.op = .const_double;
            ins.data = .{ .constant = .{ .double = v } };
        },
        .boolean => |v| {
            ins.op = .const_bool;
            ins.data = .{ .constant = .{ .bool = v } };
        },
    }
}
