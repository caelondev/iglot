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
const typed_ast = @import("../../../frontend/sema/typed_ast.zig");
const SemaType = @import("../../../frontend/sema/type_table.zig").SemaType;
const inst = @import("../instruction.zig");
const IglotIR = @import("../ir.zig").IglotIR;
const canZeroInitType = @import("../../../frontend/sema/expressions/validate_array_expr.zig").canZeroInitType;

pub fn buildArrayExpr(ir: *IglotIR, allocator: std.mem.Allocator, a: *const typed_ast.TypedArrayExpr) !?inst.VReg {
    const arr = a.sema_type.array;
    return switch (arr.size) {
        .dynamic => try buildDynamic(ir, allocator, a),
        .known => try buildFixed(ir, allocator, a),

        .unbounded,
        .infer,
        .unknown,
        => unreachable,
    };
}

pub fn buildDynamic(ir: *IglotIR, allocator: std.mem.Allocator, a: *const typed_ast.TypedArrayExpr) !?inst.VReg {
    const dest = ir.current_fn.newVReg();
    const init_elems = try allocator.alloc(inst.VReg, a.elements.len);

    for (a.elements, 0..) |elem, i| {
        init_elems[i] = try ir.buildExpression(allocator, elem) orelse return null;
    }

    try ir.emit(allocator, .{
        .op = .dyn_array_pack,
        .sema_type = a.sema_type,
        .result = dest,
        .operands = init_elems,
        .data = .{ .size = init_elems.len },
    });

    return dest;
}

pub fn buildFixed(ir: *IglotIR, allocator: std.mem.Allocator, a: *const typed_ast.TypedArrayExpr) !?inst.VReg {
    const dest = ir.current_fn.newVReg();
    const arr = a.sema_type.array;
    const arr_size: usize = @intCast(arr.size.known);
    const elems = try allocator.alloc(inst.VReg, arr_size);

    // evaluate every written element first. codegen moves them into a
    // consecutive window, so the vregs here don't need to be adjacent.
    for (a.elements, 0..) |elem, i| {
        elems[i] = try ir.buildExpression(allocator, elem) orelse return null;
    }

    // fewer elements than the size means zero init, fill the rest
    if (a.elements.len < arr_size) {
        const elem_ty = arr.element_type;

        if (elem_ty.* == .array) {
            // nested arrays need a fresh zero array per slot, otherwise
            // every slot would alias the same one
            for (a.elements.len..arr_size) |i| {
                elems[i] = try emitZero(ir, allocator, elem_ty);
            }
        } else {
            // scalars: emit the zero once and reuse the vreg
            const zero = try emitZero(ir, allocator, elem_ty);
            for (a.elements.len..arr_size) |i| elems[i] = zero;
        }
    }

    try ir.emit(allocator, .{
        .op = .array_pack,
        .sema_type = a.sema_type,
        .result = dest,
        .operands = elems,
        .data = .{ .size = elems.len },
    });

    return dest;
}

/// emits the zero value for a type and returns its vreg. nested arrays recurse.
fn emitZero(ir: *IglotIR, allocator: std.mem.Allocator, ty: *SemaType) anyerror!inst.VReg {
    std.debug.assert(canZeroInitType(ty));
    const dest = ir.current_fn.newVReg();

    switch (ty.*) {
        .int => try emitConst(ir, allocator, .const_int, ty, dest, .{ .int = 0 }),
        .wideint => try emitConst(ir, allocator, .const_wideint, ty, dest, .{ .wideint = 0 }),
        .float => try emitConst(ir, allocator, .const_float, ty, dest, .{ .float = 0.0 }),
        .double => try emitConst(ir, allocator, .const_double, ty, dest, .{ .double = 0.0 }),
        .bool => try emitConst(ir, allocator, .const_bool, ty, dest, .{ .bool = false }),
        .string => try emitConst(ir, allocator, .const_string, ty, dest, .{ .string = "" }),
        .nullable => try emitConst(ir, allocator, .const_null, ty, dest, .null),

        .array => |inner| {
            const n: usize = @intCast(inner.size.known);
            const elems = try allocator.alloc(inst.VReg, n);
            for (elems) |*slot| {
                slot.* = try emitZero(ir, allocator, inner.element_type);
            }
            try ir.emit(allocator, .{
                .op = .array_pack,
                .sema_type = ty.*,
                .result = dest,
                .operands = elems,
                .data = .{ .size = n },
            });
        },
        else => unreachable,
    }

    return dest;
}

fn emitConst(
    ir: *IglotIR,
    allocator: std.mem.Allocator,
    op: inst.Opcode,
    ty: *SemaType,
    dest: inst.VReg,
    value: inst.ConstantValue,
) !void {
    try ir.emit(allocator, .{
        .op = op,
        .sema_type = ty.*,
        .result = dest,
        .operands = &.{},
        .data = .{ .constant = value },
    });
}
