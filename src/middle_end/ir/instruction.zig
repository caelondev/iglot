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
const SemaType = @import("../../frontend/sema/type_table.zig").SemaType;
const Span = @import("../../frontend/lexer/tokens.zig").Span;

pub const VReg = struct { id: u32 };

pub const BlockRef = struct { id: u32 };
pub const GlobalRef = struct { id: u32 };
pub const FunctionRef = struct { id: u32 };

pub const Opcode = enum {
    // arithmetic
    add,
    sub,
    mul,
    div,
    mod,
    neg,

    // logical
    not,
    @"and",
    @"or",

    // comparisons
    cmp_lt,
    cmp_le,
    cmp_gt,
    cmp_ge,
    cmp_eq,
    cmp_ne,

    // data movement
    mov,
    unwrap_null,

    // load
    load_global,
    store_global,
    load_fn,
    load_builtin_fn,

    // array
    dyn_array_pack,
    dyn_array_get,
    dyn_array_set,
    dyn_array_len,
    array_pack,
    array_get,
    array_set,

    // struct
    struct_pack,
    struct_get,
    struct_set,

    // control flow
    br,
    cond_br,
    ret,
    ret_void,

    // calls
    call,
    call_builtin,
    param,

    // strings
    string_len,
    string_get,
    string_set,
    string_next,

    // constants
    const_int,
    const_wideint,
    const_float,
    const_double,
    const_string,
    const_char,
    const_bool,
    const_fn,
    const_null,

    // casts
    // TODO: maybe implement a general purpose caster
    char_to_int,
    int_to_char,

    @"unreachable",
};

pub const Instruction = struct {
    op: Opcode,
    sema_type: ?SemaType,
    result: ?VReg,
    operands: []const VReg,
    data: Data,
    span: Span = .empty(),
    file: u32 = 0,

    pub const Data = union(enum) {
        none: void,
        constant: ConstantValue,
        branch_target: BlockRef,
        size: usize,
        field_index: u32,
        index: VReg,
        global: GlobalRef,
        builtin: u16,
        struct_desc: u32,
        cond_branch: struct {
            true_block: BlockRef,
            false_block: BlockRef,
        },
        call: struct { callee: VReg },
    };
};

pub const ConstantValue = union(enum) {
    int: i64,
    wideint: i128,
    float: f32,
    double: f64,
    string: []const u8,
    char: u21,
    bool: bool,
    func: FunctionRef,
    null,
};

pub const Place = union(enum) {
    local: VReg,
    global: GlobalRef,
};

pub const Global = struct {
    name: []const u8,
    sema_type: SemaType,
};
