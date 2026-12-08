const std = @import("std");
const typed_ast = @import("../../../frontend/sema/typed_ast.zig");
const VReg = @import("../instruction.zig").VReg;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildForStmt(self: *IglotIR, allocator: std.mem.Allocator, f: *const typed_ast.TypedForStatement) !void {
    switch (f.iterable) {
        .range => try buildRange(self, allocator, f),
        .collection => @panic("todo"),
    }
}

fn ops(allocator: std.mem.Allocator, regs: []const VReg) ![]const VReg {
    return allocator.dupe(VReg, regs);
}

fn buildRange(self: *IglotIR, allocator: std.mem.Allocator, f: *const typed_ast.TypedForStatement) !void {
    const it = f.iterable.range;

    const init_block = try self.current_fn.newBlock(allocator, "for.init");
    const cond_block = try self.current_fn.newBlock(allocator, "for.cond");
    const body_block = try self.current_fn.newBlock(allocator, "for.body");
    const incr_block = try self.current_fn.newBlock(allocator, "for.incr");
    const merge_block = try self.current_fn.newBlock(allocator, "for.merge");

    try self.emitBranch(allocator, .{ .target = init_block.id });
    self.goToBlock(init_block);

    const start = try self.buildExpression(allocator, it.start) orelse
        std.debug.panic("for range: start failed to lower after sema passed", .{});
    const end = try self.buildExpression(allocator, it.end) orelse
        std.debug.panic("for range: end failed to lower after sema passed", .{});

    // hidden counter. its own register so `start`'s variable is never mutated
    const cur = self.current_fn.newVReg();
    try self.emit(allocator, .{
        .data = .none,
        .op = .mov,
        .operands = try ops(allocator, &.{start}),
        .result = cur,
        .sema_type = .int,
    });
    try self.emitBranch(allocator, .{ .target = cond_block.id });

    self.goToBlock(cond_block);
    const keep_going = self.current_fn.newVReg();
    try self.emit(allocator, .{
        .data = .none,
        .op = if (it.inclusive) .cmp_le else .cmp_lt,
        .operands = try ops(allocator, &.{ cur, end }),
        .result = keep_going,
        // comparisons carry the OPERAND type, codegen picks ig_lt_i / ig_le_i from it
        .sema_type = .int,
    });
    try self.emit(allocator, .{
        .data = .{ .cond_branch = .{ .true_block = body_block.id, .false_block = merge_block.id } },
        .op = .cond_br,
        .operands = try ops(allocator, &.{keep_going}),
        .result = null,
        .sema_type = .void,
    });

    self.goToBlock(body_block);
    const i_reg = self.current_fn.newVReg();
    try self.emit(allocator, .{
        .data = .none,
        .op = .mov,
        .operands = try ops(allocator, &.{cur}),
        .result = i_reg,
        .sema_type = .int,
    });

    try self.current_scope.declare(allocator, f.value.value, i_reg);
    try self.loop_stack.append(allocator, .{
        .break_block = merge_block.id,
        .continue_block = incr_block.id,
    });

    try self.buildStmt(allocator, f.body.*);

    _ = self.loop_stack.pop();

    if (!self.current_block.isTerminated()) {
        try self.emitBranch(allocator, .{ .target = incr_block.id });
    }

    self.goToBlock(incr_block);

    if (it.inclusive) {
        // stop at `end` before adding 1, so `..= maxInt` can't overflow
        const advance_block = try self.current_fn.newBlock(allocator, "for.advance");
        const at_end = self.current_fn.newVReg();
        try self.emit(allocator, .{
            .data = .none,
            .op = .cmp_eq,
            .operands = try ops(allocator, &.{ cur, end }),
            .result = at_end,
            .sema_type = .int, // operand type, same reason as above
        });
        try self.emit(allocator, .{
            .data = .{ .cond_branch = .{ .true_block = merge_block.id, .false_block = advance_block.id } },
            .op = .cond_br,
            .operands = try ops(allocator, &.{at_end}),
            .result = null,
            .sema_type = .void,
        });
        self.goToBlock(advance_block);
    }

    const one = self.current_fn.newVReg();
    try self.emit(allocator, .{
        .data = .{ .constant = .{ .int = 1 } },
        .op = .const_int,
        .operands = &.{},
        .result = one,
        .sema_type = .int,
    });
    try self.emit(allocator, .{
        .data = .none,
        .op = .add,
        .operands = try ops(allocator, &.{ cur, one }),
        .result = cur,
        .sema_type = .int,
    });
    try self.emitBranch(allocator, .{ .target = cond_block.id });

    self.goToBlock(merge_block);
}
