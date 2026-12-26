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
const ast = @import("../../../frontend/parser/ast.zig");
const inst = @import("../instruction.zig");
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildContinueExpr(self: *IglotIR, allocator: std.mem.Allocator, c: *const ast.ContinueExpression) !?inst.VReg {
    _ = c;
    const top_loop = self.loop_stack.getLast();

    try self.emit(allocator, .{
        .data = .{ .branch_target = top_loop.continue_block },
        .op = .br,
        .operands = &.{},
        .result = null,
        .sema_type = null,
    });

    // continue is noreturn, it produces no value
    return null;
}
