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
const inst = @import("../ir/instruction.zig");
const Function = @import("../ir/function.zig").Function;

pub fn run(allocator: std.mem.Allocator, f: *Function, did_change: *bool) !void {
    const defs = try allocator.alloc(std.ArrayList(*inst.Instruction), f.next_vreg_id);
    for (defs) |*d| d.* = .empty;

    for (f.blocks.items) |bb| {
        for (bb.instructions.items) |*ins| {
            if (ins.result) |r| try defs[r.id].append(allocator, ins);
        }
    }

    var live: std.AutoHashMapUnmanaged(*inst.Instruction, void) = .empty;
    var worklist: std.ArrayList(*inst.Instruction) = .empty;

    for (f.blocks.items) |bb| {
        for (bb.instructions.items) |*ins| {
            if (!isPure(ins.*) or ins.result == null) {
                try live.put(allocator, ins, {});
                try worklist.append(allocator, ins);
            }
        }
    }

    while (worklist.pop()) |ins| {
        for (ins.operands) |v| try markDefs(allocator, defs, &live, &worklist, v);

        var buf: [1]inst.VReg = undefined;
        for (dataVregs(ins, &buf)) |v| try markDefs(allocator, defs, &live, &worklist, v);
    }

    for (f.blocks.items) |bb| {
        var w: usize = 0;
        for (bb.instructions.items) |*ins| {
            if (live.contains(ins)) {
                bb.instructions.items[w] = ins.*;
                w += 1;
            } else {
                did_change.* = true;
            }
        }
        bb.instructions.shrinkRetainingCapacity(w);
    }
}

fn markDefs(
    allocator: std.mem.Allocator,
    defs: []const std.ArrayList(*inst.Instruction),
    live: *std.AutoHashMapUnmanaged(*inst.Instruction, void),
    worklist: *std.ArrayList(*inst.Instruction),
    v: inst.VReg,
) !void {
    for (defs[v.id].items) |d| {
        const gop = try live.getOrPut(allocator, d);
        if (gop.found_existing) continue;
        try worklist.append(allocator, d);
    }
}

fn dataVregs(ins: *const inst.Instruction, buf: *[1]inst.VReg) []const inst.VReg {
    switch (ins.data) {
        .index => |v| {
            buf[0] = v;
            return buf[0..1];
        },
        .call => |c| {
            buf[0] = c.callee;
            return buf[0..1];
        },
        .none,
        .constant,
        .branch_target,
        .size,
        .field_index,
        .global,
        .builtin,
        .struct_desc,
        .cond_branch,
        => return buf[0..0],
    }
}

fn isPure(i: inst.Instruction) bool {
    return switch (i.op) {
        // constants
        .const_int,
        .const_wideint,
        .const_bool,
        .const_double,
        .const_float,
        .const_fn,
        .const_null,
        .const_string,
        .const_char,

        // loads and moves
        .mov,
        .param,
        .load_builtin_fn,
        .load_fn,
        .load_global,

        // can't trap
        .@"and",
        .@"or",
        .not,
        .cmp_eq,
        .cmp_ne,
        .cmp_lt,
        .cmp_le,
        .cmp_gt,
        .cmp_ge,

        // allocation / field read, nothing observable if unused
        .array_pack,
        .dyn_array_pack,
        .struct_pack,
        .struct_get,
        .string_len,
        .dyn_array_len,
        => true,

        // can trap (overflow, div by zero, oob, null)
        .add,
        .sub,
        .mul,
        .div,
        .mod,
        .neg,
        .array_get,
        .dyn_array_get,
        .unwrap_null,
        .string_get,
        .string_next,
        .char_to_int,
        .int_to_char,

        // writes
        .array_set,
        .dyn_array_set,
        .string_set,
        .struct_set,
        .store_global,

        // calls
        .call,
        .call_builtin,

        // control flow
        .br,
        .cond_br,
        .ret,
        .ret_void,
        .@"unreachable",
        => false,
    };
}
