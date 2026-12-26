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

pub fn validateWhileStatement(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    w: *const ast.WhileStatement,
) anyerror!?typed_ast.TypedWhileStatement {
    sema.loop_depth += 1;
    defer sema.loop_depth -= 1;

    const cond = try sema.validateExpression(allocator, &w.condition, w.condition.span, null) orelse return null;

    if (!cond.sem_type.eql(.bool)) {
        try sema.reportError(allocator, .{
            .span = cond.span,
            .kind = .{
                .TypeMismatch = .{ .expected = .bool, .found = cond.sem_type },
            },
        });

        return null;
    }

    const body = try allocator.create(typed_ast.TypedStmt);
    body.* = try sema.validateStatement(allocator, w.body) orelse return null;
    return .{
        .body = body,
        .span = w.span,
        .condition = cond,
    };
}
