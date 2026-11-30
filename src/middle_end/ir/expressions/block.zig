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
