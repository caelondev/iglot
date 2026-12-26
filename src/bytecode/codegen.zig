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
const bc = @import("bytecode.zig");
const Module = @import("module.zig").Module;
const Span = @import("../frontend/lexer/tokens.zig").Span;
const IrModule = @import("../middle_end/ir/module.zig").Module;
const IrVReg = @import("../middle_end/ir/instruction.zig").VReg;
const IrInstruction = @import("../middle_end/ir/instruction.zig").Instruction;
const IrFunction = @import("../middle_end/ir/function.zig").Function;
const IrBasicBlock = @import("../middle_end/ir/basic_block.zig").BasicBlock;

const binary = @import("codegen/binary.zig").binary;
const unary = @import("codegen/unary.zig").unary;

pub const IglotCodegen = struct {
    module: Module,

    block_start: std.ArrayList(u32),
    current_fn_ref: u32,
    reg_count: u16,
    next_block: ?u32,
    window_base: u16,

    const Self = @This();
    pub fn init() Self {
        return .{
            .module = .init(),
            .block_start = .empty,
            .reg_count = 0,
            .current_fn_ref = 0,
            .next_block = null,
            .window_base = 0,
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.module.deinit(allocator);
        self.block_start.deinit(allocator);
    }

    pub fn generate(self: *Self, allocator: std.mem.Allocator, ir_module: *const IrModule) !*Module {
        self.module.global_count = @intCast(ir_module.globals.items.len);
        try self.module.struct_descs.appendSlice(allocator, ir_module.struct_descs.items);
        try self.module.files.appendSlice(allocator, ir_module.files.items);

        for (ir_module.functions.items) |f| {
            const id = try self.module.declareFunction(allocator, f.function_name, @intCast(f.params.items.len), f.ret_type);
            if (std.mem.eql(u8, f.function_name, "main")) self.module.entry = id;
            if (std.mem.eql(u8, f.function_name, "@$__global_init")) self.module.init_fn = id;
        }

        for (ir_module.functions.items, 0..) |f, i| {
            self.current_fn_ref = @intCast(i);
            self.reg_count = @intCast(f.params.items.len);
            self.window_base = @intCast(f.next_vreg_id);

            const expected = try self.computeBlockStarts(allocator, f.*);

            for (f.blocks.items) |block| {
                self.next_block = nextBlockId(f.blocks.items, block.id.id);
                for (block.instructions.items) |ins| {
                    self.module.cur_loc = .{ .file = ins.file, .span = ins.span };
                    try self.genInstruction(allocator, ins);
                }
            }

            std.debug.assert(self.module.functions.items[i].code.items.len == expected);

            self.module.functions.items[self.current_fn_ref].reg_count = self.reg_count;
        }

        const module = try allocator.create(Module);
        module.* = self.module;
        self.module = .init();
        return module;
    }

    pub fn reg(self: *Self, v: IrVReg) !u16 {
        if (v.id >= bc.no_reg)
            return error.RegisterLimitExceeded;

        const r: u16 = @intCast(v.id);
        self.reg_count = @max(self.reg_count, r + 1);
        return r;
    }

    fn genInstruction(self: *Self, allocator: std.mem.Allocator, ins: IrInstruction) !void {
        switch (ins.op) {
            .const_int,
            .const_wideint,
            .const_float,
            .const_double,
            .const_string,
            .const_bool,
            .const_fn,
            .const_char,
            .const_null,
            => _ = try self.genConstant(allocator, ins),

            .ret => try self.emit(allocator, .r(.ig_ret, try self.reg(ins.operands[0]))),
            .ret_void => try self.emit(allocator, .n(.ig_ret_void)),

            .store_global => try self.emit(allocator, .ri(.ig_store_global, try self.reg(ins.operands[0]), ins.data.global.id)),
            .load_global => try self.emit(allocator, .ri(.ig_load_global, try self.reg(ins.result.?), ins.data.global.id)),
            .array_pack => try self.genArrayPack(allocator, ins),
            .dyn_array_pack => try self.genDynArrayPack(allocator, ins),
            .struct_pack => try self.genStructPack(allocator, ins),

            .string_len => try self.emit(allocator, .rr(.ig_string_len, try self.reg(ins.result.?), try self.reg(ins.operands[0]))),
            .dyn_array_len => try self.emit(allocator, .rr(.ig_dyn_array_len, try self.reg(ins.result.?), try self.reg(ins.operands[0]))),

            .param => try self.emit(allocator, .ri(.ig_load_param, try self.reg(ins.result.?), ins.operands[0].id)),

            .add,
            .mul,
            .div,
            .sub,
            .mod,
            .cmp_eq,
            .cmp_ne,
            .cmp_le,
            .cmp_ge,
            .cmp_lt,
            .cmp_gt,
            => try binary(self, allocator, ins),

            .neg => try unary(self, allocator, ins),
            .not => try self.emit(allocator, .rr(.ig_not, try self.reg(ins.result.?), try self.reg(ins.operands[0]))),

            .@"and" => try self.emit(allocator, .rrr(.ig_and, try self.reg(ins.result.?), try self.reg(ins.operands[0]), try self.reg(ins.operands[1]))),
            .@"or" => try self.emit(allocator, .rrr(.ig_or, try self.reg(ins.result.?), try self.reg(ins.operands[0]), try self.reg(ins.operands[1]))),

            .mov => try self.emit(allocator, .rr(.ig_mov, try self.reg(ins.result.?), try self.reg(ins.operands[0]))),
            .br => try self.genBranch(allocator, ins),
            .cond_br => try self.genBranch(allocator, ins),

            .load_fn => try self.emit(allocator, .ri(.ig_load_fn, try self.reg(ins.result.?), ins.data.constant.func.id)),
            .load_builtin_fn => try self.emit(allocator, .ri(.ig_load_builtin_fn, try self.reg(ins.result.?), ins.data.builtin)),
            .call => try self.getCall(allocator, ins),
            .call_builtin => try self.genBuiltinCall(allocator, ins),
            .array_get => try self.emit(allocator, .rrr(.ig_array_get, try self.reg(ins.result.?), try self.reg(ins.operands[0]), try self.reg(ins.data.index))),
            .array_set => try self.emit(allocator, .rrr(.ig_array_set, try self.reg(ins.operands[0]), try self.reg(ins.data.index), try self.reg(ins.operands[1]))),
            .dyn_array_get => try self.emit(allocator, .rrr(.ig_dyn_array_get, try self.reg(ins.result.?), try self.reg(ins.operands[0]), try self.reg(ins.data.index))),
            .dyn_array_set => try self.emit(allocator, .rrr(.ig_dyn_array_set, try self.reg(ins.operands[0]), try self.reg(ins.data.index), try self.reg(ins.operands[1]))),
            .string_get => try self.emit(allocator, .rrr(.ig_string_get, try self.reg(ins.result.?), try self.reg(ins.operands[0]), try self.reg(ins.data.index))),
            .string_set => try self.emit(allocator, .rrr(.ig_string_set, try self.reg(ins.operands[0]), try self.reg(ins.data.index), try self.reg(ins.operands[1]))),
            .struct_get => {
                try self.emit(allocator, .rr(.ig_struct_get, try self.reg(ins.result.?), try self.reg(ins.operands[0])));
                try self.emit(allocator, .i(.ig_extra, ins.data.field_index));
            },
            .char_to_int, .int_to_char => try self.emit(allocator, .rr(
                if (ins.op == .char_to_int) .ig_char_to_int else .ig_int_to_char,
                try self.reg(ins.result.?),
                try self.reg(ins.operands[0]),
            )),
            .string_next => try self.emit(allocator, .rrr(
                .ig_string_next,
                try self.reg(ins.result.?),
                try self.reg(ins.operands[0]),
                try self.reg(ins.operands[1]),
            )),
            .struct_set => {
                try self.emit(allocator, .rr(.ig_struct_set, try self.reg(ins.operands[0]), try self.reg(ins.operands[1])));
                try self.emit(allocator, .i(.ig_extra, ins.data.field_index));
            },
            .unwrap_null => try self.emit(allocator, .rr(.ig_null_unwrap, try self.reg(ins.result.?), try self.reg(ins.operands[0]))),

            else => {
                std.debug.print("unimplemented ir op: {s}\n", .{@tagName(ins.op)});
                return error.UnimplementedOpcode;
            },
        }
    }

    fn genConstant(self: *IglotCodegen, allocator: std.mem.Allocator, ins: IrInstruction) !u16 {
        const dest = try self.reg(ins.result.?);
        const pool = &self.module.constants;
        const I = bc.Instruction;

        switch (ins.data.constant) {
            .int => |v| try self.emit(allocator, I.ri(.ig_const_i, dest, try pool.addInt(allocator, v))),
            .wideint => |v| try self.emit(allocator, I.ri(.ig_const_w, dest, try pool.addWideInt(allocator, v))),
            .float => |v| try self.emit(allocator, I.ri(.ig_const_f, dest, try pool.addFloat(allocator, v))),
            .double => |v| try self.emit(allocator, I.ri(.ig_const_d, dest, try pool.addDouble(allocator, v))),
            .string => |s| try self.emit(allocator, I.ri(.ig_const_str, dest, try pool.addString(allocator, s))),
            .bool => |b| try self.emit(allocator, I.ri(.ig_const_bool, dest, @intFromBool(b))),
            .func => |f| try self.emit(allocator, I.ri(.ig_const_fn, dest, f.id)),
            .char => |c| try self.emit(allocator, I.ri(.ig_const_char, dest, try pool.addChar(allocator, c))),
            .null => try self.emit(allocator, I.r(.ig_const_null, dest)),
        }

        return dest;
    }

    fn genBranch(self: *Self, allocator: std.mem.Allocator, ins: IrInstruction) !void {
        switch (ins.data) {
            .branch_target => |t| {
                if (self.next_block == t.id) return;
                try self.emit(allocator, .i(.ig_jmp, self.block_start.items[t.id]));
            },
            .cond_branch => |cb| {
                const cond = try self.reg(ins.operands[0]);
                const to_true = self.block_start.items[cb.true_block.id];
                const to_false = self.block_start.items[cb.false_block.id];

                if (self.next_block == cb.true_block.id) {
                    try self.emit(allocator, .ri(.ig_jmp_ifnot, cond, to_false));
                } else if (self.next_block == cb.false_block.id) {
                    try self.emit(allocator, .ri(.ig_jmp_if, cond, to_true));
                } else {
                    try self.emit(allocator, .ri(.ig_jmp_ifnot, cond, to_false));
                    try self.emit(allocator, .i(.ig_jmp, to_true));
                }
            },
            else => unreachable,
        }
    }

    pub fn emit(self: *Self, allocator: std.mem.Allocator, inst: bc.Instruction) !void {
        _ = try self.module.emit(allocator, self.current_fn_ref, inst);
    }

    fn computeBlockStarts(self: *Self, allocator: std.mem.Allocator, f: IrFunction) !u32 {
        self.block_start.clearRetainingCapacity();
        try self.block_start.resize(allocator, f.blocks.items.len);

        var pc: u32 = 0;
        for (f.blocks.items) |block| {
            const next_block = nextBlockId(f.blocks.items, block.id.id);
            self.block_start.items[block.id.id] = pc;
            for (block.instructions.items) |ins| pc += instructionCount(ins, next_block);
        }
        return pc;
    }

    fn isContiguous(ops: []const IrVReg) bool {
        if (ops.len < 2) return true;
        for (ops[1..], 1..) |op, i| {
            if (op.id != ops[0].id + i) return false;
        }
        return true;
    }

    /// number of `mov`s genPackBase will emit for these operands.
    /// must match genPackBase exactly, since computeBlockStarts relies on it.
    fn packCopies(ops: []const IrVReg) u32 {
        if (ops.len == 0 or isContiguous(ops)) return 0;
        return @intCast(ops.len);
    }

    /// returns the first register of the operand range, copying the operands
    /// into the scratch window first if they aren't already consecutive.
    fn genPackBase(self: *Self, allocator: std.mem.Allocator, ops: []const IrVReg) !u16 {
        if (ops.len == 0) return self.window_base;

        if (isContiguous(ops)) {
            for (ops) |op| _ = try self.reg(op); // keeps reg_count accurate
            return try self.reg(ops[0]);
        }

        const count: u16 = @intCast(ops.len);
        const window = self.window_base;
        if (@as(u32, window) + count >= bc.no_reg) return error.RegisterLimitExceeded;
        self.reg_count = @max(self.reg_count, window + count);

        for (ops, 0..) |op, i| {
            try self.emit(allocator, .rr(.ig_mov, window + @as(u16, @intCast(i)), try self.reg(op)));
        }
        return window;
    }

    fn instructionCount(ins: IrInstruction, next: ?u32) u32 {
        if (ins.op == .array_pack or ins.op == .dyn_array_pack) return 1 + packCopies(ins.operands);
        if (ins.op == .struct_pack) return 2 + packCopies(ins.operands);

        return switch (ins.data) {
            .branch_target => |t| if (next == t.id) 0 else 1,
            .cond_branch => |cb| if (next == cb.true_block.id or next == cb.false_block.id) 1 else 2,
            .call => 2 + @as(u32, @intCast(ins.operands.len)),
            .builtin => 1 + @as(u32, @intCast(ins.operands.len)),
            .field_index => 2,
            else => 1,
        };
    }

    fn nextBlockId(blocks: []const *IrBasicBlock, rel_idx: usize) ?u32 {
        return if (rel_idx + 1 < blocks.len) blocks[rel_idx + 1].id.id else null;
    }

    fn getCall(self: *Self, allocator: std.mem.Allocator, inst: IrInstruction) !void {
        const argc: u16 = @intCast(inst.operands.len);
        const window = self.window_base;
        self.reg_count = @max(self.reg_count, window + 1 + argc);

        try self.emit(allocator, .rr(.ig_mov, window, try self.reg(inst.data.call.callee)));
        for (inst.operands, 0..) |arg, i| {
            try self.emit(allocator, .rr(.ig_mov, window + 1 + @as(u16, @intCast(i)), try self.reg(arg)));
        }

        const dst = if (inst.result) |r| try self.reg(r) else bc.no_reg;
        try self.emit(allocator, .rrr(.ig_call, window, argc, dst));
    }

    fn genBuiltinCall(self: *Self, allocator: std.mem.Allocator, inst: IrInstruction) !void {
        const argc: u16 = @intCast(inst.operands.len);
        const window = self.window_base;
        self.reg_count = @max(self.reg_count, window + 1 + argc);

        try self.emit(allocator, .rr(.ig_mov, window, try self.reg(inst.data.call.callee)));
        for (inst.operands, 0..) |arg, i| {
            try self.emit(allocator, .rr(.ig_mov, window + 1 + @as(u16, @intCast(i)), try self.reg(arg)));
        }

        const is_void = std.meta.activeTag(inst.sema_type.?) == .void;
        const dst = if (is_void) bc.no_reg else try self.reg(inst.result.?);
        try self.emit(allocator, .rrr(.ig_call_builtin, window, argc, dst));
    }

    fn genArrayPack(self: *Self, allocator: std.mem.Allocator, inst: IrInstruction) !void {
        const base = try self.genPackBase(allocator, inst.operands);
        try self.emit(allocator, .rrr(.ig_array_pack, try self.reg(inst.result.?), base, @intCast(inst.operands.len)));
    }

    fn genDynArrayPack(self: *Self, allocator: std.mem.Allocator, inst: IrInstruction) !void {
        const base = try self.genPackBase(allocator, inst.operands);
        try self.emit(allocator, .rrr(.ig_dyn_array_pack, try self.reg(inst.result.?), base, @intCast(inst.operands.len)));
    }

    fn genStructPack(self: *Self, allocator: std.mem.Allocator, inst: IrInstruction) !void {
        const base = try self.genPackBase(allocator, inst.operands);
        try self.emit(allocator, .rr(.ig_struct_pack, try self.reg(inst.result.?), base));
        try self.emit(allocator, .i(.ig_extra, inst.data.struct_desc));
    }
};
