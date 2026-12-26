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

pub const IglotOpcode = enum(u8) {
    // suffixes: i = int (i64), w = wideint (i128), f = float (f32), d = double (f64)

    // 0x00 misc
    ig_nop = 0x00,

    // 0x10 - 0x40 arithmetic
    ig_add_i = 0x10,
    ig_sub_i = 0x11,
    ig_mul_i = 0x12,
    ig_div_i = 0x13,
    ig_mod_i = 0x14,
    ig_neg_i = 0x15,

    ig_add_w = 0x20,
    ig_sub_w = 0x21,
    ig_mul_w = 0x22,
    ig_div_w = 0x23,
    ig_mod_w = 0x24,
    ig_neg_w = 0x25,

    ig_add_f = 0x30,
    ig_sub_f = 0x31,
    ig_mul_f = 0x32,
    ig_div_f = 0x33,
    ig_mod_f = 0x34,
    ig_neg_f = 0x35,

    ig_add_d = 0x40,
    ig_sub_d = 0x41,
    ig_mul_d = 0x42,
    ig_div_d = 0x43,
    ig_mod_d = 0x44,
    ig_neg_d = 0x45,

    // 0x50 logical
    ig_not = 0x50,
    ig_and = 0x51,
    ig_or = 0x52,

    // 0x60 - 0x90 comparisons
    ig_lt_i = 0x60,
    ig_le_i = 0x61,
    ig_gt_i = 0x62,
    ig_ge_i = 0x63,
    ig_eq_i = 0x64,
    ig_ne_i = 0x65,

    ig_lt_w = 0x70,
    ig_le_w = 0x71,
    ig_gt_w = 0x72,
    ig_ge_w = 0x73,
    ig_eq_w = 0x74,
    ig_ne_w = 0x75,

    ig_lt_f = 0x80,
    ig_le_f = 0x81,
    ig_gt_f = 0x82,
    ig_ge_f = 0x83,
    ig_eq_f = 0x84,
    ig_ne_f = 0x85,

    ig_lt_d = 0x90,
    ig_le_d = 0x91,
    ig_gt_d = 0x92,
    ig_ge_d = 0x93,
    ig_eq_d = 0x94,
    ig_ne_d = 0x95,

    // 0xA0 strings and nullables
    ig_eq_str = 0xA0,
    ig_ne_str = 0xA1,
    ig_string_len = 0xA2,
    ig_string_get = 0xA3,
    ig_string_set = 0xA4,
    //   ig_string_next  a = dest char, b = string, c = byte cursor (read AND written)
    ig_string_next = 0xA5,

    ig_eq_null = 0xA6,
    ig_ne_null = 0xA7,
    ig_null_unwrap = 0xA8,

    // 0xB0 casts
    ig_char_to_int = 0xB0,
    ig_int_to_char = 0xB1, // errors on an invalid codepoint

    // 0xC0 data movement
    ig_mov = 0xC0,
    ig_load_global = 0xC1,
    ig_store_global = 0xC2,
    ig_load_fn = 0xC3,
    ig_load_param = 0xC4,
    ig_load_builtin_fn = 0xC5,

    // 0xD0 constants
    ig_const_i = 0xD0,
    ig_const_w = 0xD1,
    ig_const_f = 0xD2,
    ig_const_d = 0xD3,
    ig_const_str = 0xD4,
    ig_const_char = 0xD5,
    ig_const_bool = 0xD6,
    ig_const_fn = 0xD7,
    ig_const_null = 0xD8,

    // 0xE0 control flow and calls
    ig_jmp = 0xE0,
    ig_jmp_if = 0xE1,
    ig_jmp_ifnot = 0xE2,
    ig_ret = 0xE3,
    ig_ret_void = 0xE4,

    //   ig_call  a = window start: function id in r[a], arguments in r[a+1 .. r[a+b]]
    //            b = argument count
    //            c = caller register that receives the result (no_reg for void)
    //   the callee's frame starts at r[a+1], so its r0 is argument 0
    ig_call = 0xE5,

    //   ig_call_builtin  a = window start: r[a] unused, arguments in r[a+1 ..]
    //            b = builtin id (index into builtins.table, NOT an arg count)
    //            c = caller register that receives the result (no_reg for void)
    //            arg count comes from the table entry, not the instruction
    ig_call_builtin = 0xE6,

    // 0xF0 aggregates
    ig_array_pack = 0xF0,
    ig_array_get = 0xF1,
    ig_array_set = 0xF2,

    ig_struct_pack = 0xF3,
    ig_struct_get = 0xF4,
    ig_struct_set = 0xF5,

    ig_dyn_array_pack = 0xF6,
    ig_dyn_array_get = 0xF7,
    ig_dyn_array_set = 0xF8,
    ig_dyn_array_len = 0xF9,

    // payload word for the previous instruction, never dispatched
    ig_extra = 0xFE,
    ig_trap = 0xFF, // ir @"unreachable"

    const Self = @This();

    pub fn fromByte(byte: u8) Self {
        return @fromBackingInt(byte);
    }
};

// every instruction is exactly 8 bytes.
//
//   byte 0      op
//   byte 1      reserved (0 for now, flags later)
//   bytes 2-3   a  (u16)
//   bytes 4-5   b  (u16)
//   bytes 6-7   c  (u16)
//
// imm32 overlaps b and c: imm = b | (c << 16)
//
// formats:
//   N    nothing
//   R    a
//   RR   a, b
//   RRR  a, b, c
//   RI   a, imm32
//   I    imm32
//
// jump targets are absolute instruction indices (not byte offsets), so
// pc += 1 steps one instruction and patching is just writing an index.

pub const no_reg: u16 = 0xFFFF; // "no destination", used by void calls

pub const OperandFormat = enum { n, r, rr, rrr, ri, i };

pub const Instruction = extern struct {
    op: IglotOpcode,
    reserved: u8 = 0,
    a: u16 = 0,
    b: u16 = 0,
    c: u16 = 0,

    comptime {
        std.debug.assert(@sizeOf(Instruction) == 8);
    }

    pub fn imm(self: Instruction) u32 {
        return @as(u32, self.b) | (@as(u32, self.c) << 16);
    }

    pub fn setImm(self: *Instruction, value: u32) void {
        self.b = @truncate(value);
        self.c = @truncate(value >> 16);
    }

    pub fn n(op: IglotOpcode) Instruction {
        return .{ .op = op };
    }
    pub fn r(op: IglotOpcode, a: u16) Instruction {
        return .{ .op = op, .a = a };
    }
    pub fn rr(op: IglotOpcode, a: u16, b: u16) Instruction {
        return .{ .op = op, .a = a, .b = b };
    }
    pub fn rrr(op: IglotOpcode, a: u16, b: u16, c: u16) Instruction {
        return .{ .op = op, .a = a, .b = b, .c = c };
    }
    pub fn ri(op: IglotOpcode, a: u16, value: u32) Instruction {
        var ins: Instruction = .{ .op = op, .a = a };
        ins.setImm(value);
        return ins;
    }
    pub fn i(op: IglotOpcode, value: u32) Instruction {
        return ri(op, 0, value);
    }
};

pub fn format(op: IglotOpcode) OperandFormat {
    return switch (op) {
        .ig_nop,
        .ig_ret_void,
        .ig_trap,
        => .n,

        .ig_ret,
        .ig_const_null,
        => .r,

        .ig_neg_i,
        .ig_neg_w,
        .ig_neg_f,
        .ig_neg_d,
        .ig_not,
        .ig_mov,
        .ig_struct_pack,
        .ig_struct_get,
        .ig_struct_set,
        .ig_null_unwrap,
        .ig_eq_null,
        .ig_ne_null,
        .ig_string_len,
        .ig_dyn_array_len,
        => .rr,

        .ig_add_i,
        .ig_sub_i,
        .ig_mul_i,
        .ig_div_i,
        .ig_mod_i,
        .ig_add_w,
        .ig_sub_w,
        .ig_mul_w,
        .ig_div_w,
        .ig_mod_w,
        .ig_add_f,
        .ig_sub_f,
        .ig_mul_f,
        .ig_div_f,
        .ig_mod_f,
        .ig_add_d,
        .ig_sub_d,
        .ig_mul_d,
        .ig_div_d,
        .ig_mod_d,
        .ig_and,
        .ig_or,
        .ig_lt_i,
        .ig_le_i,
        .ig_gt_i,
        .ig_ge_i,
        .ig_eq_i,
        .ig_ne_i,
        .ig_lt_w,
        .ig_le_w,
        .ig_gt_w,
        .ig_ge_w,
        .ig_eq_w,
        .ig_ne_w,
        .ig_lt_f,
        .ig_le_f,
        .ig_gt_f,
        .ig_ge_f,
        .ig_eq_f,
        .ig_ne_f,
        .ig_lt_d,
        .ig_le_d,
        .ig_gt_d,
        .ig_ge_d,
        .ig_eq_d,
        .ig_ne_d,
        .ig_eq_str,
        .ig_ne_str,
        .ig_call,
        .ig_call_builtin,
        .ig_array_pack,
        .ig_array_get,
        .ig_array_set,
        .ig_dyn_array_pack,
        .ig_dyn_array_get,
        .ig_dyn_array_set,
        .ig_string_get,
        .ig_string_set,
        .ig_string_next,
        .ig_char_to_int,
        .ig_int_to_char,
        => .rrr,

        .ig_load_global,
        .ig_store_global,
        .ig_load_fn,
        .ig_load_builtin_fn,
        .ig_load_param,
        .ig_const_i,
        .ig_const_w,
        .ig_const_f,
        .ig_const_d,
        .ig_const_str,
        .ig_const_char,
        .ig_const_bool,
        .ig_const_fn,
        .ig_jmp_if,
        .ig_jmp_ifnot,
        => .ri,

        .ig_jmp, .ig_extra => .i,
    };
}

pub fn name(op: IglotOpcode) []const u8 {
    return @tagName(op)[3..]; // strip "ig_"
}
