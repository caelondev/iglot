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
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;
const tt = @import("../type_table.zig");
const ast = @import("../../parser/ast.zig");
const typed_ast = @import("../typed_ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;

pub fn validateIfStatement(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    f: *const ast.IfStatement,
) anyerror!?typed_ast.TypedIfStatement {
    const cond = try sema.validateExpression(allocator, f.condition, f.condition.span, null) orelse return null;

    if (cond.sem_type != .bool) {
        try sema.reportError(allocator, .{
            .kind = .{ .TypeMismatch = .{ .expected = .bool, .found = cond.sem_type } },
            .span = cond.span,
        });
    }

    const conseq = try sema.validateStatement(allocator, f.consequence) orelse return null;

    const conseq_ptr = try allocator.create(typed_ast.TypedStmt);
    conseq_ptr.* = conseq;

    if (f.alternative == null) {
        return .{
            .condition = cond,
            .consequence = conseq_ptr,
            .alternative = null,
        };
    }

    const a = f.alternative orelse unreachable;
    const alt = try sema.validateStatement(allocator, a) orelse return null;

    const alt_ptr = try allocator.create(typed_ast.TypedStmt);
    alt_ptr.* = alt;

    return .{
        .condition = cond,
        .consequence = conseq_ptr,
        .alternative = alt_ptr,
    };
}
