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
const TokenKind = @import("../../../frontend/lexer/tokens.zig").TokenKind;
const inst = @import("../instruction.zig");
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildUnaryExpr(ir: *IglotIR, allocator: std.mem.Allocator, u: *const typed_ast.TypedUnaryExpr) !?inst.VReg {
    const rhs_reg = try ir.buildExpression(allocator, u.rhs) orelse return null;
    const dest = ir.current_fn.newVReg();
    const op: inst.Opcode = switch (u.operator) {
        .bang => .not,
        .minus => .neg,
        else => unreachable,
    };

    try ir.emit(allocator, .{
        .op = op,
        .sema_type = u.rhs.sem_type,
        .data = .none,
        .operands = try allocator.dupe(inst.VReg, &.{rhs_reg}),
        .result = dest,
    });

    return dest;
}
