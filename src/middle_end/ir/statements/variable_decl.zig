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
const inst = @import("../instruction.zig");
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildVariableDecl(self: *IglotIR, allocator: std.mem.Allocator, v: *const typed_ast.TypedVariableDeclaration) !void {
    const value_reg = try self.buildExpression(allocator, v.value) orelse {
        // noreturn value, e.g. `x ::= break;`
        // no value to bind, block is already terminated by the break
        return;
    };

    try self.current_scope.declare(allocator, v.identifier.value, value_reg);
}
