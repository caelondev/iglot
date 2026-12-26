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
const inst = @import("../instruction.zig");
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildIfStmt(
    ir: *IglotIR,
    allocator: std.mem.Allocator,
    i: *const typed_ast.TypedIfStatement,
) !void {
    const cond_blk = try ir.current_fn.newBlock(allocator, "if.cond");
    const then_blk = try ir.current_fn.newBlock(allocator, "if.then");
    const alt_blk = try ir.current_fn.newBlock(allocator, "if.alt");
    const merge_blk = try ir.current_fn.newBlock(allocator, "if.merge");

    try ir.emit(allocator, .{
        .data = .{ .branch_target = cond_blk.id },
        .op = .br,
        .operands = &.{},
        .result = null,
        .sema_type = null,
    });

    ir.goToBlock(cond_blk);

    const cond_ref = try ir.buildExpression(allocator, i.condition) orelse {
        // noreturn value, e.g. `x ::= break;`
        // no value to bind, block is already terminated by the break
        return;
    };

    try ir.emit(allocator, .{
        .data = .{
            .cond_branch = .{
                .true_block = then_blk.id,
                .false_block = alt_blk.id,
            },
        },
        .op = .cond_br,
        .operands = try allocator.dupe(inst.VReg, &.{cond_ref}),
        .result = null,
        .sema_type = null,
    });

    ir.goToBlock(then_blk);

    try ir.buildStmt(allocator, i.consequence.*);

    if (!ir.current_block.isTerminated()) {
        try ir.emit(allocator, .{
            .data = .{ .branch_target = merge_blk.id },
            .op = .br,
            .operands = &.{},
            .result = null,
            .sema_type = null,
        });
    }

    ir.goToBlock(alt_blk);

    if (i.alternative) |alt| {
        try ir.buildStmt(allocator, alt.*);
    }

    if (!ir.current_block.isTerminated()) {
        try ir.emit(allocator, .{
            .data = .{ .branch_target = merge_blk.id },
            .op = .br,
            .operands = &.{},
            .result = null,
            .sema_type = null,
        });
    }

    ir.goToBlock(merge_blk);
}
