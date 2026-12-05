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
