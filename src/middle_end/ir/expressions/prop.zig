const std = @import("std");
const ast = @import("../../../frontend/parser/ast.zig");
const typed_ast = @import("../../../frontend/sema/typed_ast.zig");
const inst = @import("../instruction.zig");
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;
const BlockExpressionContext = @import("../ir.zig").BlockExpressionContext;

pub fn buildPropExpr(self: *IglotIR, allocator: std.mem.Allocator, p: *const typed_ast.TypedPropExpr) !?inst.VReg {
    const block = getBlock(self, p.label);
    const value_dest = try self.buildExpression(allocator, p.value) orelse return null;

    try self.emit(allocator, .{
        .op = .mov,
        .operands = try allocator.dupe(inst.VReg, &.{value_dest}),
        .sema_type = p.sema_type,
        .data = .none,
        .result = block.yield_dest,
    });

    try self.emit(allocator, .{
        .op = .br,
        .operands = &.{},
        .sema_type = p.sema_type,
        .data = .{ .branch_target = block.end_block.id },
        .result = null,
    });

    // `br` terminates the current block, so nothing else may be appended to it.
    // The builder still lowers any statements written after `prop`, so we move
    // it to a fresh block that nothing jumps to. That unreachable code lands
    // here instead of running after the `br`.
    const dead = try self.current_fn.newBlock(allocator, "prop.dead");
    self.goToBlock(dead);

    // prop is noreturn
    return null;
}

fn getBlock(self: *IglotIR, label: []const u8) BlockExpressionContext {
    var i = self.block_expr_stack.items.len;
    while (i > 0) {
        i -= 1;
        const block = self.block_expr_stack.items[i];
        if (std.mem.eql(u8, block.name, label)) return block;
    }
    unreachable;
}
