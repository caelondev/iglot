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
const typed_ast = @import("../../../frontend/sema/typed_ast.zig");
const inst = @import("../instruction.zig");
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildBlockExpr(self: *IglotIR, allocator: std.mem.Allocator, b: *const typed_ast.TypedBlockExpr) !?inst.VReg {
    const dest = self.current_fn.newVReg();
    const exit = try self.current_fn.newBlock(allocator, "block.end");

    const idx = self.block_expr_stack.items.len;
    try self.block_expr_stack.append(allocator, .{
        .name = b.name,
        .yield_dest = dest,
        .end_block = exit,
    });

    defer self.block_expr_stack.shrinkRetainingCapacity(idx);
    try self.buildScopedStmt(allocator, b.body);
    self.goToBlock(exit);
    return dest;
}
