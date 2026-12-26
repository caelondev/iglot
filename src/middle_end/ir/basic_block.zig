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
const inst = @import("instruction.zig");

pub const BasicBlock = struct {
    name: []const u8,
    id: inst.BlockRef,
    instructions: std.ArrayList(inst.Instruction),

    const Self = @This();
    pub fn init(name: []const u8, ref: inst.BlockRef) Self {
        return .{
            .name = name,
            .id = ref,
            .instructions = .empty,
        };
    }

    pub fn isTerminated(self: *Self) bool {
        if (self.instructions.items.len == 0) return false;

        const last_inst = self.instructions.items[self.instructions.items.len - 1];
        return switch (last_inst.op) {
            .br, .cond_br, .ret, .ret_void => true,
            else => false,
        };
    }
};
