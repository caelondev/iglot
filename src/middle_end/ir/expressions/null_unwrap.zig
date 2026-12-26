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

pub fn buildNullUnwrapExpr(ir: *IglotIR, allocator: std.mem.Allocator, n: *const typed_ast.TypedNullUnwrap) !?inst.VReg {
    const src = try ir.buildExpression(allocator, n.left) orelse return null;
    const dest = ir.current_fn.newVReg();

    try ir.emit(allocator, .{
        .data = .none,
        .op = .unwrap_null,
        .operands = try allocator.dupe(inst.VReg, &.{src}),
        .result = dest,
        .sema_type = n.left.sem_type,
    });

    return dest;
}
