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

pub fn validateBinaryExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    b: *const ast.BinaryExpression,
    span: Span,
    expected_type: ?tt.SemaType,
) anyerror!?*typed_ast.TypedExpr {
    const is_or_else = b.operator == .or_else;
    const is_eq = b.operator == .equal_to or b.operator == .not_equal_to;

    const left_expected: ?tt.SemaType = if (is_or_else) blk: {
        const et = expected_type orelse break :blk null;
        const payload = try allocator.create(tt.SemaType);
        payload.* = et;
        break :blk .{ .nullable = payload };
    } else expected_type;

    const left = try sema.validateExpression(allocator, b.left, b.left.span, left_expected) orelse return null;
    if (left.sem_type == .err) return null;

    if (is_or_else and left.sem_type != .nullable) {
        try sema.reportError(allocator, .{
            .span = left.span,
            .kind = .{ .OrElseNotNullable = .{ .found = left.sem_type } },
        });
        return null;
    }

    const right_expected = if (is_or_else) left.sem_type.nullable.* else left.sem_type;
    const right = try sema.validateExpression(allocator, b.right, b.right.span, right_expected) orelse return null;
    if (right.sem_type == .err) return null;

    const l_null = left.sem_type == .null;
    const r_null = right.sem_type == .null;
    const null_cmp = is_eq and (l_null or r_null);

    const l_char = left.sem_type == .char;
    const r_char = right.sem_type == .char;
    const l_ok = l_char or left.sem_type == .int;
    const r_ok = r_char or right.sem_type == .int;

    if (!is_or_else and (l_char or r_char) and l_ok and r_ok) {
        const result: tt.SemaType = switch (b.operator) {
            .equal_to,
            .not_equal_to,
            .less,
            .greater,
            .less_equal_to,
            .greater_equal_to,
            => .bool,

            // char + int and int + char stay char, char + char is an int
            .plus => if (l_char and r_char) .int else .char,
            // only char - int stays char
            .minus => if (l_char and !r_char) .char else .int,
            .asterisk, .slash, .modulo => .int,

            else => unreachable,
        };

        const node = try allocator.create(typed_ast.TypedExpr);
        node.* = .{
            .span = span,
            .sem_type = result,
            .kind = .{ .binary = .{ .left = left, .right = right, .operator = b.operator } },
        };
        return node;
    }

    if (!is_or_else and !null_cmp and !left.sem_type.eql(right.sem_type)) {
        try sema.reportError(allocator, .{
            .span = Span.mergeFromSpans(b.left.span, b.right.span),
            .kind = .{
                .InvalidBinaryExpressionType = .{ .left = left.sem_type, .right = right.sem_type, .operator = b.operator },
            },
        });
        return null;
    }

    return switch (b.operator) {
        .plus,
        .minus,
        .asterisk,
        .slash,
        .modulo,
        => blk: {
            if (!left.sem_type.is_numerical()) {
                try sema.reportError(allocator, .{
                    .span = Span.mergeFromSpans(b.left.span, b.right.span),
                    .kind = .{
                        .TypeMismatch = .{ .expected = .number, .found = left.sem_type },
                    },
                });
                return null;
            }

            const node = try allocator.create(typed_ast.TypedExpr);
            node.* = .{
                .span = span,
                .sem_type = left.sem_type,
                .kind = .{ .binary = .{ .left = left, .right = right, .operator = b.operator } },
            };
            break :blk node;
        },

        .less,
        .greater,
        .less_equal_to,
        .greater_equal_to,
        => blk: {
            if (!left.sem_type.is_numerical()) {
                try sema.reportError(allocator, .{
                    .span = Span.mergeFromSpans(b.left.span, b.right.span),
                    .kind = .{
                        .TypeMismatch = .{ .expected = .number, .found = left.sem_type },
                    },
                });
                return null;
            }

            const node = try allocator.create(typed_ast.TypedExpr);
            node.* = .{
                .span = span,
                .sem_type = .bool,
                .kind = .{ .binary = .{ .left = left, .right = right, .operator = b.operator } },
            };
            break :blk node;
        },

        .equal_to, .not_equal_to => blk: {
            // comparing against null is only valid if the other side is nullable
            if (null_cmp) {
                const other = if (l_null) right else left;
                if (other.sem_type != .nullable) {
                    try sema.reportError(allocator, .{
                        .span = Span.mergeFromSpans(b.left.span, b.right.span),
                        .kind = .{
                            .InvalidBinaryExpressionType = .{ .left = left.sem_type, .right = right.sem_type, .operator = b.operator },
                        },
                    });
                    return null;
                }
            }

            const node = try allocator.create(typed_ast.TypedExpr);
            node.* = .{
                .span = span,
                .sem_type = .bool,
                .kind = .{ .binary = .{ .left = left, .right = right, .operator = b.operator } },
            };
            break :blk node;
        },

        .@"and", .@"or" => blk: {
            const node = try allocator.create(typed_ast.TypedExpr);
            node.* = .{
                .span = span,
                .sem_type = .bool,
                .kind = .{ .binary = .{ .left = left, .right = right, .operator = b.operator } },
            };
            break :blk node;
        },

        .or_else => blk: {
            const payload = left.sem_type.nullable.*;

            if (!payload.eql(right.sem_type)) {
                try sema.reportError(allocator, .{
                    .span = right.span,
                    .kind = .{ .TypeMismatch = .{ .expected = payload, .found = right.sem_type } },
                });
                return null;
            }

            const node = try allocator.create(typed_ast.TypedExpr);
            node.* = .{
                .span = span,
                .sem_type = payload,
                .kind = .{ .binary = .{ .left = left, .right = right, .operator = b.operator } },
            };
            break :blk node;
        },

        else => unreachable,
    };
}
