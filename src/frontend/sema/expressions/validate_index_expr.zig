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
const tt = @import("../type_table.zig");
const ast = @import("../../parser/ast.zig");
const typed_ast = @import("../typed_ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;

const Indexable = struct {
    kind: IglotDiagnostic.Indexable,
    element: tt.SemaType,
};

pub fn validateIndexExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    a: *const ast.IndexExpression,
    span: Span,
) anyerror!?*typed_ast.TypedExpr {
    const left = try sema.validateExpression(allocator, a.left, a.left.span, null) orelse return null;

    const indexable = classifyIndexable(left.sem_type) orelse {
        try sema.reportError(allocator, .{
            .span = a.left.span,
            .kind = .{
                .InvalidIndexOperand = .{
                    .found_type = left.sem_type,
                },
            },
        });
        return null;
    };

    const index = try sema.validateExpression(allocator, a.index, a.index.span, null) orelse return null;

    if (!isIntegerType(index.sem_type)) {
        try sema.reportError(allocator, .{
            .span = index.span,
            .kind = .{
                .InvalidIndexType = .{
                    .found = index.sem_type,
                    .left = indexable.kind,
                },
            },
        });
    }

    const node = try allocator.create(typed_ast.TypedExpr);
    node.* = .{
        .span = span,
        .sem_type = indexable.element,
        .place = switch (left.place) {
            .value => .value,
            .place => |p| .{ .place = .{
                .mutability = p.mutability,
                .root = p.root,
                .projected = true,
            } },
        },
        .kind = .{
            .index = .{
                .left = left,
                .index = index,
                .sema_type = indexable.element,
            },
        },
    };

    return node;
}

fn classifyIndexable(left_t: tt.SemaType) ?Indexable {
    return switch (left_t) {
        .array => |arr| {
            const kind: IglotDiagnostic.Indexable = switch (arr.size) {
                .dynamic => .dynamic_array,
                .unbounded => .fixed_array,
                .known => .fixed_array,
                .infer, .unknown => return null,
            };

            return .{
                .kind = kind,
                .element = arr.element_type.*,
            };
        },
        .string => .{ .kind = .string, .element = .char },

        .constant,
        .any,
        .bool,
        .char,
        .double,
        .err,
        .float,
        .function,
        .int,
        .number,
        .void,
        .wideint,
        .@"struct",
        .nullable,
        .null,
        .noreturn,
        .generic_function,
        => null,
    };
}

fn isIntegerType(idx: tt.SemaType) bool {
    return switch (idx) {
        .err,
        .wideint,
        .int,
        => true,

        .any,
        .nullable,
        .bool,
        .char,
        .constant,
        .double,
        .float,
        .function,
        .number,
        .string,
        .void,
        .@"struct",
        .noreturn,
        .null,
        .generic_function,
        .array,
        => false,
    };
}
