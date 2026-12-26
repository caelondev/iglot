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

pub fn buildLoopStmt(self: *IglotIR, allocator: std.mem.Allocator, l: *const typed_ast.TypedLoopStatement) !void {
    const loop_start_blk = try self.current_fn.newBlock(allocator, "loop.start");
    const loop_end_blk = try self.current_fn.newBlock(allocator, "loop.end");

    try self.emit(allocator, .{
        .op = .br,
        .data = .{ .branch_target = loop_start_blk.id },
        .operands = &.{},
        .result = null,
        .sema_type = null,
    });

    self.goToBlock(loop_start_blk);
    try self.pushLoopContext(allocator, .{
        .break_block = loop_end_blk.id,
        .continue_block = loop_start_blk.id,
    });

    defer {
        self.goToBlock(loop_end_blk);
        self.popLoopContext();
    }

    try self.buildScopedStmt(allocator, l.body);

    if (!self.current_block.isTerminated()) {
        try self.emit(allocator, .{
            .op = .br,
            .result = null,
            .sema_type = null,
            .data = .{ .branch_target = loop_start_blk.id },
            .operands = &.{},
        });
    }
}
