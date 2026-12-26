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
const i = @import("../../middle_end/ir/instruction.zig");
const bc = @import("../bytecode.zig");
const IglotCodegen = @import("../codegen.zig").IglotCodegen;
const SemaType = @import("../../frontend/sema/type_table.zig").SemaType;

pub fn unary(self: *IglotCodegen, allocator: std.mem.Allocator, inst: i.Instruction) !void {
    const op: bc.IglotOpcode = switch (inst.sema_type.?) {
        .int => .ig_neg_i,
        .wideint => .ig_neg_w,
        .float => .ig_neg_f,
        .double => .ig_neg_d,
        else => unreachable,
    };

    try self.emit(allocator, .rr(op, try self.reg(inst.result.?), try self.reg(inst.operands[0])));
}
