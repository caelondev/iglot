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
const VReg = @import("../instruction.zig").VReg;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildForStmt(self: *IglotIR, allocator: std.mem.Allocator, f: *const typed_ast.TypedForStatement) !void {
    switch (f.iterable) {
        .range => try buildRange(self, allocator, f),
        .collection => try buildCollection(self, allocator, f),
    }
}

fn ops(allocator: std.mem.Allocator, regs: []const VReg) ![]const VReg {
    return allocator.dupe(VReg, regs);
}

fn buildCollection(self: *IglotIR, allocator: std.mem.Allocator, f: *const typed_ast.TypedForStatement) !void {
    const it = f.iterable.collection;
    const is_string = it.value.sem_type == .string;

    const init_block = try self.current_fn.newBlock(allocator, "for.init");
    const cond_block = try self.current_fn.newBlock(allocator, "for.cond");
    const body_block = try self.current_fn.newBlock(allocator, "for.body");
    const incr_block = try self.current_fn.newBlock(allocator, "for.incr");
    const merge_block = try self.current_fn.newBlock(allocator, "for.merge");

    try self.emitBranch(allocator, .{ .target = init_block.id });
    self.goToBlock(init_block);

    const coll = try self.buildExpression(allocator, it.value) orelse
        std.debug.panic("for collection: iterable failed to lower after sema passed", .{});

    const coll_len = self.current_fn.newVReg();
    try self.emitObjLen(allocator, it, coll, coll_len);

    const zero = self.current_fn.newVReg();
    try self.emit(allocator, .{
        .op = .const_int,
        .operands = &.{},
        .result = zero,
        .sema_type = .int,
        .data = .{ .constant = .{ .int = 0 } },
    });

    // hidden counter
    const idx = self.current_fn.newVReg();
    try self.emit(allocator, .{
        .data = .none,
        .op = .mov,
        .operands = try ops(allocator, &.{zero}),
        .result = idx,
        .sema_type = .int,
    });

    try self.emitBranch(allocator, .{ .target = cond_block.id });
    self.goToBlock(cond_block);

    const keep = self.current_fn.newVReg();
    try self.emit(allocator, .{
        .op = .cmp_lt,
        .data = .none,
        .operands = try ops(allocator, &.{ idx, coll_len }),
        .result = keep,
        .sema_type = .int,
    });
    try self.emitBranch(allocator, .{ .cond_branch = .{
        .condition = keep,
        .true_block = body_block.id,
        .false_block = merge_block.id,
    } });

    self.goToBlock(body_block);

    if (f.index) |index_name| {
        const i_reg = self.current_fn.newVReg();
        try self.emit(allocator, .{
            .op = .mov,
            .sema_type = .int,
            .data = .none,
            .operands = try ops(allocator, &.{idx}),
            .result = i_reg,
        });
        try self.current_scope.declare(allocator, index_name.value, i_reg);
    }

    const elem_reg = if (is_string) blk: {
        const ch = self.current_fn.newVReg();
        try self.emit(allocator, .{
            .op = .string_next,
            .sema_type = .char,
            .data = .none,
            .operands = try ops(allocator, &.{ coll, idx }),
            .result = ch,
        });
        break :blk ch;
    } else try self.emitElemLoad(allocator, coll, idx, it.value.sem_type);
    try self.current_scope.declare(allocator, f.value.value, elem_reg);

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

    if (!is_string) {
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
            .operands = try ops(allocator, &.{ idx, one }),
            .result = idx,
            .sema_type = .int,
        });
    }
    try self.emitBranch(allocator, .{ .target = cond_block.id });

    self.goToBlock(merge_block);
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
        .sema_type = .int,
    });
    try self.emitBranch(allocator, .{ .cond_branch = .{ .condition = keep_going, .true_block = body_block.id, .false_block = merge_block.id } });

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
            .sema_type = .int,
        });
        try self.emitBranch(allocator, .{ .cond_branch = .{ .condition = at_end, .true_block = merge_block.id, .false_block = advance_block.id } });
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
