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
const InkDye = @import("inkdye");
const bc = @import("../bytecode/bytecode.zig");
const builtins = @import("builtins.zig");
const singleton = @import("singleton.zig");
const crash = @import("crash_report.zig");
const Module = @import("../bytecode/module.zig").Module;
const IglotValue = @import("values.zig").IglotValue;
const ObjectHeap = @import("object_heap.zig").ObjectHeap;
const Kitsune = @import("kitsune.zig").Kitsune;
const KitsuneError = @import("kitsune.zig").KitsuneError;

pub const IglotRuntimeError = error{
    NoCallFrame,
    DivisionByZero,
    UnimplementedOpcode,
    IntegerOverflow,
    NoEntryPoint,
    InvalidEntryReturnType,
    IndexOutOfBounds,
    NullUnwrap,
    CharNotByte,
    InvalidUtf8,
    InvalidChar,
} || builtins.BuiltinIglotFunctionError || KitsuneError;

pub const CallFrame = struct {
    id: u32,
    code: []const bc.Instruction, // what this frame executes, fetched with code[pc]
    pc: u32, // next instruction in that code
    base: u32, // where this frame's r0 sits in the shared register stack
    end: u32, // base + reg_count, so a return knows how far to shrink back
    ret_reg: u16, // caller register that receives the result (bc.no_reg if unused)
};

pub const IglotVM = struct {
    module: *const Module,
    globals: std.ArrayList(IglotValue),
    regs: std.ArrayList(IglotValue),
    frames: std.ArrayList(CallFrame),
    object_heap: ObjectHeap,
    kitsune: Kitsune,
    ctx: builtins.Context,
    payload: crash.Payload,

    const Self = @This();

    pub fn init(module: *const Module, ctx: builtins.Context) Self {
        return .{
            .module = module,
            .globals = .empty,
            .regs = .empty,
            .frames = .empty,
            .object_heap = .init(ctx.gpa),
            .kitsune = .init(ctx.gpa),
            .ctx = ctx,
            .payload = .none,
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.globals.deinit(allocator);
        self.regs.deinit(allocator);
        self.frames.deinit(allocator);
        self.object_heap.deinit();
        self.kitsune.deinit();
    }

    pub fn run(
        self: *Self,
        allocator: std.mem.Allocator,
        entry: ?u32,
        w: *std.Io.Writer,
        dye: *InkDye.RuntimeChameleon,
    ) IglotRuntimeError!IglotValue {
        return self.runInner(allocator, entry) catch |e| {
            crash.report(w, dye, allocator, self.module, self.frames.items, self.payload, e) catch {};
            w.flush() catch {};
            std.process.exit(crash.exitCode(e));
        };
    }

    pub fn runInner(self: *Self, allocator: std.mem.Allocator, entry: ?u32) !IglotValue {
        self.kitsune.bind(self);
        try self.validateModule(entry);
        try self.globals.appendNTimes(allocator, singleton.IGLOT__NULL, self.module.global_count);
        if (self.module.init_fn) |f| _ = try self.execute(allocator, f);
        return self.execute(allocator, entry.?);
    }

    fn validateModule(self: *Self, entry: ?u32) !void {
        if (entry == null) return error.NoEntryPoint;
        const main = self.module.functions.items[entry.?];
        if (main.ret_type != .void) return error.InvalidEntryReturnType;
    }

    fn pushFrame(self: *Self, allocator: std.mem.Allocator, func_id: u32, base: u32, ret_reg: u16) !void {
        const func = &self.module.functions.items[func_id];
        const end = base + func.reg_count;
        const old_len = self.regs.items.len;

        if (end > old_len) {
            try self.regs.resize(allocator, end);
            @memset(self.regs.items[old_len..end], singleton.IGLOT__NULL);
        }

        try self.frames.append(allocator, .{
            .id = func_id,
            .code = func.code.items,
            .pc = 0,
            .base = base,
            .end = end,
            .ret_reg = ret_reg,
        });
    }

    fn getCurrentFrame(self: *Self) !*CallFrame {
        if (self.frames.items.len == 0) return error.NoCallFrame;
        return &self.frames.items[self.frames.items.len - 1];
    }

    fn execute(self: *Self, allocator: std.mem.Allocator, func_id: u32) IglotRuntimeError!IglotValue {
        try self.pushFrame(allocator, func_id, 0, bc.no_reg);

        var frame = try self.getCurrentFrame();
        var regs = self.regs.items[frame.base..];
        const pool = &self.module.constants;

        while (true) {
            const ins = frame.code[frame.pc];
            frame.pc += 1;

            switch (ins.op) {
                .ig_const_i => regs[ins.a] = .{ .int = pool.ints.items[ins.imm()] },
                .ig_const_w => regs[ins.a] = .{ .wideint = pool.wideints.items[ins.imm()] },
                .ig_const_f => regs[ins.a] = .{ .float = pool.floats.items[ins.imm()] },
                .ig_const_d => regs[ins.a] = .{ .double = pool.doubles.items[ins.imm()] },
                .ig_const_char => regs[ins.a] = .{ .char = pool.chars.items[ins.imm()] },
                .ig_const_str => {
                    const val = pool.strings.items[ins.imm()];
                    const ref = try self.object_heap.createString(val);
                    regs[ins.a] = .{ .heap_ref = ref };
                    try self.kitsune.poll();
                },

                .ig_const_bool => regs[ins.a] = boolValue(ins.imm() == 1),
                .ig_const_null => regs[ins.a] = singleton.IGLOT__NULL,

                .ig_load_global => regs[ins.a] = self.globals.items[ins.imm()],
                .ig_store_global => self.globals.items[ins.imm()] = regs[ins.a],
                .ig_load_param => regs[ins.a] = regs[ins.imm()],

                .ig_add_i => regs[ins.a] = .{ .int = regs[ins.b].int +% regs[ins.c].int },
                .ig_sub_i => regs[ins.a] = .{ .int = regs[ins.b].int -% regs[ins.c].int },
                .ig_mul_i => regs[ins.a] = .{ .int = regs[ins.b].int *% regs[ins.c].int },
                .ig_div_i => regs[ins.a] = .{ .int = try divInt(i64, regs[ins.b].int, regs[ins.c].int) },
                .ig_mod_i => regs[ins.a] = .{ .int = @mod(regs[ins.b].int, regs[ins.c].int) },

                .ig_add_w => regs[ins.a] = .{ .wideint = regs[ins.b].wideint +% regs[ins.c].wideint },
                .ig_sub_w => regs[ins.a] = .{ .wideint = regs[ins.b].wideint -% regs[ins.c].wideint },
                .ig_mul_w => regs[ins.a] = .{ .wideint = regs[ins.b].wideint *% regs[ins.c].wideint },
                .ig_div_w => regs[ins.a] = .{ .wideint = try divInt(i128, regs[ins.b].wideint, regs[ins.c].wideint) },
                .ig_mod_w => regs[ins.a] = .{ .wideint = @mod(regs[ins.b].wideint, regs[ins.c].wideint) },

                .ig_add_f => regs[ins.a] = .{ .float = regs[ins.b].float + regs[ins.c].float },
                .ig_sub_f => regs[ins.a] = .{ .float = regs[ins.b].float - regs[ins.c].float },
                .ig_mul_f => regs[ins.a] = .{ .float = regs[ins.b].float * regs[ins.c].float },
                .ig_div_f => regs[ins.a] = .{ .float = regs[ins.b].float / regs[ins.c].float },
                .ig_mod_f => regs[ins.a] = .{ .float = @mod(regs[ins.b].float, regs[ins.c].float) },

                .ig_add_d => regs[ins.a] = .{ .double = regs[ins.b].double + regs[ins.c].double },
                .ig_sub_d => regs[ins.a] = .{ .double = regs[ins.b].double - regs[ins.c].double },
                .ig_mul_d => regs[ins.a] = .{ .double = regs[ins.b].double * regs[ins.c].double },
                .ig_div_d => regs[ins.a] = .{ .double = regs[ins.b].double / regs[ins.c].double },
                .ig_mod_d => regs[ins.a] = .{ .double = @mod(regs[ins.b].double, regs[ins.c].double) },

                .ig_lt_i => regs[ins.a] = cmp(.int, .lt, regs[ins.b], regs[ins.c]),
                .ig_le_i => regs[ins.a] = cmp(.int, .lte, regs[ins.b], regs[ins.c]),
                .ig_gt_i => regs[ins.a] = cmp(.int, .gt, regs[ins.b], regs[ins.c]),
                .ig_ge_i => regs[ins.a] = cmp(.int, .gte, regs[ins.b], regs[ins.c]),
                .ig_eq_i => regs[ins.a] = cmp(.int, .eq, regs[ins.b], regs[ins.c]),
                .ig_ne_i => regs[ins.a] = cmp(.int, .neq, regs[ins.b], regs[ins.c]),

                .ig_lt_w => regs[ins.a] = cmp(.wideint, .lt, regs[ins.b], regs[ins.c]),
                .ig_le_w => regs[ins.a] = cmp(.wideint, .lte, regs[ins.b], regs[ins.c]),
                .ig_gt_w => regs[ins.a] = cmp(.wideint, .gt, regs[ins.b], regs[ins.c]),
                .ig_ge_w => regs[ins.a] = cmp(.wideint, .gte, regs[ins.b], regs[ins.c]),
                .ig_eq_w => regs[ins.a] = cmp(.wideint, .eq, regs[ins.b], regs[ins.c]),
                .ig_ne_w => regs[ins.a] = cmp(.wideint, .neq, regs[ins.b], regs[ins.c]),

                .ig_lt_f => regs[ins.a] = cmp(.float, .lt, regs[ins.b], regs[ins.c]),
                .ig_le_f => regs[ins.a] = cmp(.float, .lte, regs[ins.b], regs[ins.c]),
                .ig_gt_f => regs[ins.a] = cmp(.float, .gt, regs[ins.b], regs[ins.c]),
                .ig_ge_f => regs[ins.a] = cmp(.float, .gte, regs[ins.b], regs[ins.c]),
                .ig_eq_f => regs[ins.a] = cmp(.float, .eq, regs[ins.b], regs[ins.c]),
                .ig_ne_f => regs[ins.a] = cmp(.float, .neq, regs[ins.b], regs[ins.c]),

                .ig_lt_d => regs[ins.a] = cmp(.double, .lt, regs[ins.b], regs[ins.c]),
                .ig_le_d => regs[ins.a] = cmp(.double, .lte, regs[ins.b], regs[ins.c]),
                .ig_gt_d => regs[ins.a] = cmp(.double, .gt, regs[ins.b], regs[ins.c]),
                .ig_ge_d => regs[ins.a] = cmp(.double, .gte, regs[ins.b], regs[ins.c]),
                .ig_eq_d => regs[ins.a] = cmp(.double, .eq, regs[ins.b], regs[ins.c]),
                .ig_ne_d => regs[ins.a] = cmp(.double, .neq, regs[ins.b], regs[ins.c]),

                .ig_neg_i => regs[ins.a] = .{ .int = try negInt(regs, ins) },
                .ig_neg_w => regs[ins.a] = .{ .wideint = try negWideInt(regs, ins) },

                .ig_neg_f => regs[ins.a] = .{ .float = -regs[ins.b].float },
                .ig_neg_d => regs[ins.a] = .{ .double = -regs[ins.b].double },
                .ig_eq_null => {
                    const a = regs[ins.b];
                    regs[ins.a] = .{ .bool = @intFromBool(isNull(a)) };
                },
                .ig_ne_null => {
                    const a = regs[ins.b];
                    regs[ins.a] = .{ .bool = @intFromBool(!isNull(a)) };
                },

                .ig_eq_str => {
                    const l_str = self.object_heap.resolveRef(regs[ins.b].heap_ref).string;
                    const r_str = self.object_heap.resolveRef(regs[ins.c].heap_ref).string;
                    regs[ins.a] = boolValue(std.mem.eql(u8, l_str.bytes, r_str.bytes));
                },

                .ig_ne_str => {
                    const l_str = self.object_heap.resolveRef(regs[ins.b].heap_ref).string;
                    const r_str = self.object_heap.resolveRef(regs[ins.c].heap_ref).string;
                    regs[ins.a] = boolValue(!std.mem.eql(u8, l_str.bytes, r_str.bytes));
                },

                .ig_and => regs[ins.a] = boolValue(regs[ins.b].bool == 1 and regs[ins.c].bool == 1),
                .ig_or => regs[ins.a] = boolValue(regs[ins.b].bool == 1 or regs[ins.c].bool == 1),
                .ig_not => regs[ins.a] = boolValue(regs[ins.b].bool == 0),

                .ig_mov => regs[ins.a] = regs[ins.b],
                .ig_null_unwrap => {
                    const src = regs[ins.b];
                    if (isNull(src)) return error.NullUnwrap;
                    regs[ins.a] = src;
                },

                .ig_jmp => frame.pc = ins.imm(),
                .ig_jmp_if => {
                    const cond = regs[ins.a].bool;
                    if (cond == 1) {
                        frame.pc = ins.imm();
                    }
                },
                .ig_jmp_ifnot => {
                    const cond = regs[ins.a].bool;
                    if (cond == 0) {
                        frame.pc = ins.imm();
                    }
                },

                .ig_load_fn, .ig_const_fn => regs[ins.a] = .{ .func = ins.imm() },
                .ig_load_builtin_fn => regs[ins.a] = .{ .builtin_ref = ins.imm() },
                .ig_array_pack => {
                    const elems = regs[ins.b..][0..ins.c];
                    const ref = try self.object_heap.createArray(elems);
                    regs[ins.a] = .{ .heap_ref = ref };
                    self.kitsune.barrierBack(ref);
                    try self.kitsune.poll();
                },
                .ig_dyn_array_pack => {
                    const elems = regs[ins.b..][0..ins.c];
                    const ref = try self.object_heap.createDynamicArray(elems);
                    regs[ins.a] = .{ .heap_ref = ref };
                    self.kitsune.barrierBack(ref);
                    try self.kitsune.poll();
                },
                .ig_struct_pack => {
                    const extra = frame.code[frame.pc];
                    frame.pc += 1;

                    const desc = &self.module.struct_descs.items[extra.imm()];
                    const fields = regs[ins.b..][0..desc.field_names.len];
                    const ref = try self.object_heap.createStructInit(desc, fields);
                    regs[ins.a] = .{ .heap_ref = ref };
                    self.kitsune.barrierBack(ref);
                    try self.kitsune.poll();
                },
                .ig_array_get => {
                    const idx = switch (regs[ins.c]) {
                        .int => |i| i,
                        .wideint => |i| i,
                        else => unreachable,
                    };

                    const arr = self.object_heap.resolveRef(regs[ins.b].heap_ref).array;
                    if (idx < 0 or idx >= arr.len) return self.indexOob(idx, arr.len);

                    regs[ins.a] = arr.elements[@intCast(idx)];
                },

                .ig_array_set => {
                    const idx = switch (regs[ins.b]) {
                        .int => |i| i,
                        .wideint => |i| i,
                        else => unreachable,
                    };

                    const arr = self.object_heap.resolveRef(regs[ins.a].heap_ref).array;
                    if (idx < 0 or idx >= arr.len) return error.IndexOutOfBounds;

                    arr.elements[@intCast(idx)] = regs[ins.c];
                    self.kitsune.barrierBack(regs[ins.a].heap_ref);
                },
                .ig_string_get => {
                    const idx = switch (regs[ins.c]) {
                        .int => |i| i,
                        .wideint => |i| i,
                        else => unreachable,
                    };

                    const str = self.object_heap.resolveRef(regs[ins.b].heap_ref).string;
                    if (idx < 0 or idx >= str.bytes.len) return self.indexOob(idx, str.bytes.len);

                    regs[ins.a] = .{ .char = str.bytes[@intCast(idx)] };
                },

                .ig_string_set => {
                    const idx = switch (regs[ins.b]) {
                        .int => |i| i,
                        .wideint => |i| i,
                        else => unreachable,
                    };

                    const str = self.object_heap.resolveRef(regs[ins.a].heap_ref).string;
                    if (idx < 0 or idx >= str.bytes.len) return self.indexOob(idx, str.bytes.len);

                    const c = regs[ins.c].char;
                    if (c > 0x7F) return self.charNotByte(c);

                    str.bytes[@intCast(idx)] = @intCast(c);
                },
                .ig_string_next => {
                    const idx = regs[ins.c].int;
                    const str = self.object_heap.resolveRef(regs[ins.b].heap_ref).string;
                    if (idx < 0 or idx >= str.bytes.len) return self.indexOob(idx, str.bytes.len);

                    const at: usize = @intCast(idx);
                    const len = std.unicode.utf8ByteSequenceLength(str.bytes[at]) catch return error.InvalidUtf8;
                    if (at + len > str.bytes.len) return error.InvalidUtf8;
                    const cp = std.unicode.utf8Decode(str.bytes[at..][0..len]) catch return error.InvalidUtf8;

                    regs[ins.a] = .{ .char = cp };
                    regs[ins.c] = .{ .int = @intCast(at + len) };
                },
                .ig_dyn_array_get => {
                    const idx = switch (regs[ins.c]) {
                        .int => |i| i,
                        .wideint => |i| i,
                        else => unreachable,
                    };

                    const arr = self.object_heap.resolveRef(regs[ins.b].heap_ref).dynamic_array;
                    if (idx < 0 or idx >= arr.len) return self.indexOob(idx, arr.len);

                    regs[ins.a] = arr.elements[@intCast(idx)];
                },

                .ig_dyn_array_set => {
                    const idx = switch (regs[ins.b]) {
                        .int => |i| i,
                        .wideint => |i| i,
                        else => unreachable,
                    };

                    const arr = self.object_heap.resolveRef(regs[ins.a].heap_ref).dynamic_array;
                    if (idx < 0 or idx >= arr.len) return self.indexOob(idx, arr.len);

                    arr.elements[@intCast(idx)] = regs[ins.c];
                    self.kitsune.barrierBack(regs[ins.a].heap_ref);
                },

                .ig_struct_get => {
                    const dest_reg = ins.a;
                    const obj_ref = regs[ins.b].heap_ref;
                    const extra = frame.code[frame.pc];
                    frame.pc += 1;

                    const obj = self.object_heap.resolveRef(obj_ref);
                    regs[dest_reg] = obj.struct_init.fields[extra.imm()];
                },
                .ig_struct_set => {
                    const obj_ref = regs[ins.a].heap_ref;
                    const rhs_reg = regs[ins.b];
                    const extra = frame.code[frame.pc];
                    frame.pc += 1;

                    const obj = self.object_heap.resolveRef(obj_ref).struct_init;
                    obj.fields[extra.imm()] = rhs_reg;
                    self.kitsune.barrierBack(regs[ins.a].heap_ref);
                },
                .ig_string_len => {
                    const str_dest = regs[ins.b];
                    const ref = self.object_heap.resolveRef(@intCast(str_dest.heap_ref)).string;
                    regs[ins.a] = .{ .int = @intCast(ref.bytes.len) };
                },
                .ig_dyn_array_len => {
                    const str_dest = regs[ins.b];
                    const ref = self.object_heap.resolveRef(@intCast(str_dest.heap_ref)).dynamic_array;
                    regs[ins.a] = .{ .int = @intCast(ref.len) };
                },

                .ig_call => {
                    const callee = regs[ins.a].func;
                    const new_base = frame.base + ins.a + 1; // skip callee

                    try self.pushFrame(allocator, callee, new_base, ins.c);

                    frame = try self.getCurrentFrame();
                    regs = self.regs.items[frame.base..];
                    try self.kitsune.poll();
                },

                .ig_call_builtin => {
                    const builtin_ref = regs[ins.a].builtin_ref;
                    const callback = builtins.table[builtin_ref];
                    const args = regs[ins.a + 1 ..][0..callback.params.len];
                    const ret_val = try callback.func(self, &self.ctx, args);
                    if (ins.c != bc.no_reg) regs[ins.c] = ret_val;
                    try self.kitsune.poll();
                },

                .ig_ret, .ig_ret_void => {
                    const value: IglotValue = if (ins.op == .ig_ret) regs[ins.a] else .{ .int = 0 };

                    const done = self.frames.pop().?;
                    if (self.frames.items.len == 0) {
                        self.regs.shrinkRetainingCapacity(done.base);
                        return value;
                    }

                    frame = try self.getCurrentFrame();
                    self.regs.shrinkRetainingCapacity(frame.end);
                    regs = self.regs.items[frame.base..];
                    if (done.ret_reg != bc.no_reg) regs[done.ret_reg] = value;
                },

                .ig_char_to_int => regs[ins.a] = .{ .int = regs[ins.b].char },

                .ig_int_to_char => {
                    const v = regs[ins.b].int;
                    if (v < 0 or v > 0x10FFFF or (v >= 0xD800 and v <= 0xDFFF)) return error.InvalidChar;
                    regs[ins.a] = .{ .char = @intCast(v) };
                },

                .ig_nop => {},

                else => return error.UnimplementedOpcode,
            }
        }
    }

    inline fn indexOob(self: *Self, idx: i128, len: usize) IglotRuntimeError {
        self.payload = .{ .index = .{ .index = idx, .len = len } };
        return error.IndexOutOfBounds;
    }

    inline fn charNotByte(self: *Self, char: u21) IglotRuntimeError {
        self.payload = .{ .char = char };
        return error.CharNotByte;
    }
};

const ValueKind = std.meta.Tag(IglotValue); // .int, .wideint, .float, .double, .func

inline fn boolValue(b: bool) IglotValue {
    return if (b) singleton.IGLOT__BOOLEAN__TRUE else singleton.IGLOT__BOOLEAN__FALSE;
}

inline fn cmp(comptime kind: ValueKind, comptime op: std.math.CompareOperator, a: IglotValue, b: IglotValue) IglotValue {
    const field = @tagName(kind);
    return boolValue(std.math.compare(@field(a, field), op, @field(b, field)));
}

inline fn negWideInt(regs: []IglotValue, ins: bc.Instruction) !i128 {
    const x = regs[ins.b].wideint;
    const result = @subWithOverflow(@as(i128, 0), x);

    if (result[1] != 0) {
        return error.IntegerOverflow;
    }

    return result[0];
}

inline fn negInt(regs: []IglotValue, ins: bc.Instruction) !i64 {
    const x = regs[ins.b].int;
    const result = @subWithOverflow(@as(i64, 0), x);

    if (result[1] != 0) {
        return error.IntegerOverflow;
    }

    return result[0];
}

inline fn divInt(comptime T: type, a: T, b: T) !T {
    if (b == 0) return error.DivisionByZero;
    if (b == -1) return 0 -% a; // minInt / -1 would overflow
    return @divTrunc(a, b);
}

inline fn isNull(value: IglotValue) bool {
    return std.meta.activeTag(value) == .null;
}
