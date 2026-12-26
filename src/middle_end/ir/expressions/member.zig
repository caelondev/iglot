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

pub fn buildMemberExpr(ir: *IglotIR, allocator: std.mem.Allocator, m: *const typed_ast.TypedMemberExpr) !?inst.VReg {
    const obj_ref = try ir.buildExpression(allocator, m.object) orelse return null;

    // sema already validated this, so we can assery active type
    const struct_type = m.object.sem_type.@"struct";
    const field_idx = struct_type.name_index_map.get(m.property.value) orelse unreachable;
    const field_type = struct_type.fields[field_idx].sema_type.*;

    const result = ir.current_fn.newVReg();
    const operands = try allocator.dupe(inst.VReg, &.{obj_ref});

    try ir.emit(allocator, .{
        .op = .struct_get,
        .sema_type = field_type,
        .result = result,
        .operands = operands,
        .data = .{ .field_index = field_idx },
    });

    return result;
}
