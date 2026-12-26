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
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildWhileStmt(self: *IglotIR, allocator: std.mem.Allocator, w: *const typed_ast.TypedWhileStatement) !void {
    const cond_block = try self.current_fn.newBlock(allocator, "while.cond");
    const body_block = try self.current_fn.newBlock(allocator, "while.body");
    const merge_block = try self.current_fn.newBlock(allocator, "while.merge");

    try self.emit(allocator, .{
        .op = .br,
        .operands = &.{},
        .sema_type = null,
        .result = null,
        .data = .{ .branch_target = cond_block.id },
    });

    self.goToBlock(cond_block);
    const cond = try self.buildExpression(allocator, w.condition) orelse return;

    try self.emit(allocator, .{
        .op = .cond_br,
        .operands = try allocator.dupe(inst.VReg, &.{cond}),
        .sema_type = null,
        .result = null,
        .data = .{
            .cond_branch = .{
                .false_block = merge_block.id,
                .true_block = body_block.id,
            },
        },
    });

    self.goToBlock(body_block);
    try self.pushLoopContext(allocator, .{ .break_block = merge_block.id, .continue_block = cond_block.id });
    defer self.popLoopContext();

    try self.buildStmt(allocator, w.body.*);
    if (!self.current_block.isTerminated()) {
        try self.emit(allocator, .{
            .op = .br,
            .operands = &.{},
            .sema_type = null,
            .result = null,
            .data = .{ .branch_target = cond_block.id },
        });
    }

    self.goToBlock(merge_block);
}
