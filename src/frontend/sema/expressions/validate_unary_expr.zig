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

pub fn validateUnaryExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    u: *const ast.UnaryExpression,
    span: Span,
    expected_type: ?tt.SemaType,
) anyerror!?*typed_ast.TypedExpr {
    const rhs = try sema.validateExpression(allocator, u.rhs, u.rhs.span, expected_type) orelse return null;
    const result_type: tt.SemaType = switch (u.operator) {
        .bang => blk: {
            if (!rhs.sem_type.eql(.bool)) {
                try sema.reportError(allocator, .{
                    .span = u.rhs.span,
                    .kind = .{
                        .TypeMismatch = .{
                            .expected = .bool,
                            .found = rhs.sem_type,
                        },
                    },
                });
                return null;
            }
            break :blk .bool;
        },
        .minus => blk: {
            if (!rhs.sem_type.is_numerical()) {
                try sema.reportError(allocator, .{
                    .span = u.rhs.span,
                    .kind = .{
                        .TypeMismatch = .{
                            .expected = .number,
                            .found = rhs.sem_type,
                        },
                    },
                });
                return null;
            }
            break :blk rhs.sem_type;
        },
        else => unreachable,
    };

    const node = try allocator.create(typed_ast.TypedExpr);
    node.* = .{
        .span = span,
        .sem_type = result_type,
        .kind = .{
            .unary = .{
                .rhs = rhs,
                .operator = u.operator,
            },
        },
    };
    return node;
}
