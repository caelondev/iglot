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
const TokenKind = @import("../../../frontend/lexer/tokens.zig").TokenKind;
const inst = @import("../instruction.zig");
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildBinaryExpr(
    ir: *IglotIR,
    allocator: std.mem.Allocator,
    b: *const typed_ast.TypedBinaryExpr,
) !?inst.VReg {
    switch (b.operator) {
        .@"and", .@"or" => return buildLogicalExpr(ir, allocator, b),
        .or_else => return buildOrelseExpr(ir, allocator, b),
        else => {},
    }

    const op = tokenToOpcode(b.operator);
    var left_ref = try ir.buildExpression(allocator, b.left) orelse return null;
    var right_ref = try ir.buildExpression(allocator, b.right) orelse return null;

    const l_char = b.left.sem_type == .char;
    const r_char = b.right.sem_type == .char;
    const has_char = l_char or r_char;

    // chars run on the int ops
    if (l_char) left_ref = try convert(ir, allocator, .char_to_int, left_ref, .int);
    if (r_char) right_ref = try convert(ir, allocator, .char_to_int, right_ref, .int);

    const dest = ir.current_fn.newVReg();
    try ir.emit(allocator, .{
        .op = op,
        .sema_type = if (has_char) .int else b.left.sem_type,
        .operands = try allocator.dupe(inst.VReg, &.{ left_ref, right_ref }),
        .result = dest,
        .data = .none,
    });

    const char_result = switch (b.operator) {
        .plus => l_char != r_char,
        .minus => l_char and !r_char,
        else => false,
    };
    if (char_result) return try convert(ir, allocator, .int_to_char, dest, .char);

    return dest;
}

fn convert(
    ir: *IglotIR,
    allocator: std.mem.Allocator,
    op: inst.Opcode,
    src: inst.VReg,
    sema_type: SemaType,
) !inst.VReg {
    const dest = ir.current_fn.newVReg();
    try ir.emit(allocator, .{
        .op = op,
        .sema_type = sema_type,
        .operands = try allocator.dupe(inst.VReg, &.{src}),
        .result = dest,
        .data = .none,
    });
    return dest;
}

fn buildOrelseExpr(
    ir: *IglotIR,
    allocator: std.mem.Allocator,
    b: *const typed_ast.TypedBinaryExpr,
) !?inst.VReg {
    const dest = ir.current_fn.newVReg();
    const lhs = try ir.buildExpression(allocator, b.left) orelse return null;
    const null_reg = (try ir.loadSymbol(allocator, "null", .null)).reg;

    const rhs_block = try ir.current_fn.newBlock(allocator, "orelse.rhs");
    const not_null_block = try ir.current_fn.newBlock(allocator, "orelse.not_null");
    const merge_block = try ir.current_fn.newBlock(allocator, "orelse.merge");

    const is_null = ir.current_fn.newVReg();
    try ir.emit(allocator, .{
        .op = .cmp_eq,
        .sema_type = b.left.sem_type,
        .operands = try allocator.dupe(inst.VReg, &.{ lhs, null_reg }),
        .result = is_null,
        .data = .none,
    });
    try ir.emit(allocator, .{
        .op = .cond_br,
        .sema_type = null,
        .operands = try allocator.dupe(inst.VReg, &.{is_null}),
        .result = null,
        .data = .{ .cond_branch = .{
            .true_block = rhs_block.id,
            .false_block = not_null_block.id,
        } },
    });

    ir.goToBlock(rhs_block);

    // if right is null, that means it diverges (emits a terminator)
    if (try ir.buildExpression(allocator, b.right)) |rhs| {
        try ir.emit(allocator, .{
            .op = .mov,
            .sema_type = b.left.sem_type,
            .operands = try allocator.dupe(inst.VReg, &.{rhs}),
            .result = dest,
            .data = .none,
        });
        try ir.emit(allocator, .{
            .op = .br,
            .sema_type = null,
            .operands = &.{},
            .result = null,
            .data = .{ .branch_target = merge_block.id },
        });
    }

    ir.goToBlock(not_null_block);
    try ir.emit(allocator, .{
        .op = .mov,
        .sema_type = b.left.sem_type,
        .operands = try allocator.dupe(inst.VReg, &.{lhs}),
        .result = dest,
        .data = .none,
    });
    try ir.emit(allocator, .{
        .op = .br,
        .sema_type = null,
        .operands = &.{},
        .result = null,
        .data = .{ .branch_target = merge_block.id },
    });

    ir.goToBlock(merge_block);
    return dest;
}

fn buildLogicalExpr(
    ir: *IglotIR,
    allocator: std.mem.Allocator,
    b: *const typed_ast.TypedBinaryExpr,
) !?inst.VReg {
    const is_and = b.operator == .@"and";

    const left_ref = try ir.buildExpression(allocator, b.left) orelse return null;

    const rhs_block = try ir.current_fn.newBlock(allocator, "logical.rhs");
    const short_block = try ir.current_fn.newBlock(allocator, "logical.short");
    const merge_block = try ir.current_fn.newBlock(allocator, "logical.merge");

    const rhs_ref = rhs_block.id;
    const short_ref = short_block.id;
    const merge_ref = merge_block.id;

    const dest = ir.current_fn.newVReg();

    try ir.emit(allocator, .{
        .op = .cond_br,
        .sema_type = b.left.sem_type,
        .operands = try allocator.dupe(inst.VReg, &.{left_ref}),
        .result = null,
        .data = .{
            .cond_branch = .{
                .true_block = if (is_and) rhs_ref else short_ref,
                .false_block = if (is_and) short_ref else rhs_ref,
            },
        },
    });

    // Short-circuit path.
    ir.goToBlock(short_block);

    try ir.emit(allocator, .{
        .op = .const_bool,
        .sema_type = b.left.sem_type,
        .operands = &.{},
        .result = dest,
        .data = .{
            .constant = .{
                .bool = !is_and,
            },
        },
    });

    try ir.emit(allocator, .{
        .op = .br,
        .sema_type = .void,
        .operands = &.{},
        .result = null,
        .data = .{
            .branch_target = merge_ref,
        },
    });

    // RHS path. This is only executed when required.
    ir.goToBlock(rhs_block);

    const right_ref = try ir.buildExpression(allocator, b.right) orelse return null;

    try ir.emit(allocator, .{
        .op = .mov,
        .sema_type = b.left.sem_type,
        .operands = try allocator.dupe(inst.VReg, &.{right_ref}),
        .result = dest,
        .data = .none,
    });

    try ir.emit(allocator, .{
        .op = .br,
        .sema_type = .void,
        .operands = &.{},
        .result = null,
        .data = .{
            .branch_target = merge_ref,
        },
    });

    // Continue after the logical expression.
    ir.goToBlock(merge_block);

    return dest;
}

fn tokenToOpcode(kind: TokenKind) inst.Opcode {
    return switch (kind) {
        .plus => .add,
        .minus => .sub,
        .asterisk => .mul,
        .slash => .div,
        .modulo => .mod,

        .less => .cmp_lt,
        .less_equal_to => .cmp_le,
        .greater => .cmp_gt,
        .greater_equal_to => .cmp_ge,
        .equal_to => .cmp_eq,
        .not_equal_to => .cmp_ne,

        .@"and" => .@"and",
        .@"or" => .@"or",
        else => unreachable,
    };
}
