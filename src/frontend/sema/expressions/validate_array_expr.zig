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

const max_array_len: usize = std.math.maxInt(u32);

pub fn validateArrayExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    a: *const ast.ArrayExpression,
    span: Span,
) anyerror!?*typed_ast.TypedExpr {
    if (!try checkArrayLen(sema, allocator, a.elements.len, span)) return null;
    const full_type = try tt.SemaType.fromTypeExpressionAllowInfer(sema, allocator, a.element_type) orelse return null;

    const arr = switch (full_type) {
        .array => |t| t,
        else => return null,
    };

    const elem_type = arr.element_type;

    // only the outermost size may be inferred: [_][2]int ok, [_][_]int not
    if (elem_type.hasInfer()) {
        try sema.reportError(allocator, .{
            .span = span,
            .kind = .ArraySizeTypeInfer,
        });
        return null;
    }

    const size: tt.SemaArraySize = switch (arr.size) {
        .unknown => return null, // const-eval failed, already reported
        .infer, .unbounded => .{ .known = a.elements.len },
        .dynamic => .dynamic,
        .known => |n| blk: {
            if (n < a.elements.len) {
                try sema.reportError(allocator, .{
                    .span = span,
                    .kind = .{ .ArraySizeMismatch = .{
                        .expected = n,
                        .found = a.elements.len,
                    } },
                });
                return null;
            }
            if (n > a.elements.len and !canZeroInitType(elem_type)) {
                try sema.reportError(allocator, .{
                    .span = span,
                    .kind = .{ .InvalidZeroInitType = .{ .kind = elem_type.* } },
                });
                return null;
            }
            break :blk .{ .known = n };
        },
    };

    const elems = try validateElements(sema, allocator, a.elements, elem_type) orelse return null;

    const result_type: tt.SemaType = .{ .array = .{
        .size = size,
        .element_type = elem_type,
    } };

    return try makeNode(allocator, span, result_type, elems);
}

pub fn canZeroInitType(kind: *tt.SemaType) bool {
    return switch (kind.*) {
        .array,
        .bool,
        .double,
        .float,
        .int,
        .nullable,
        .string,
        .wideint,
        => true,

        .any,
        .char,
        .constant,
        .err,
        .function,
        .number,
        .void,
        .null,
        .@"struct",
        .generic_function,
        .noreturn,
        => false,
    };
}

fn checkAgainstArray(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    a: *const ast.AnonymousArrayExpression,
    span: Span,
    expected: tt.SemaType,
    arr: tt.SemaType.Array,
) anyerror!?*typed_ast.TypedExpr {
    switch (arr.size) {
        .known => |n| if (n != a.elements.len) {
            try sema.reportError(allocator, .{
                .span = span,
                .kind = .{ .ArraySizeMismatch = .{
                    .expected = n,
                    .found = a.elements.len,
                } },
            });
            return null;
        },
        .unbounded => {},
        .infer => unreachable,
        .unknown => return null,
    }

    const elems = try validateElements(sema, allocator, a.elements, arr.element_type) orelse return null;

    // unbounded is a param-side constraint only. the literal itself always
    // has a concrete size, which is what the IR needs
    const result_type: tt.SemaType = if (arr.size == .unbounded)
        .{ .array = .{
            .size = .{ .known = a.elements.len },
            .element_type = arr.element_type,
        } }
    else
        expected;

    return try makeNode(allocator, span, result_type, elems);
}

fn validateElements(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    elements: []*ast.Expression,
    elem_type: *tt.SemaType,
) anyerror!?[]*typed_ast.TypedExpr {
    var typed_elems: std.ArrayList(*typed_ast.TypedExpr) = .empty;

    for (elements) |expr| {
        const typed = try sema.validateExpression(allocator, expr, expr.span, elem_type.*) orelse return null;

        if (!elem_type.accepts(typed.sem_type)) {
            try sema.reportError(allocator, .{
                .span = expr.span,
                .kind = .{ .TypeMismatch = .{
                    .expected = elem_type.*,
                    .found = typed.sem_type,
                } },
            });
            return null;
        }

        try typed_elems.append(allocator, typed);
    }

    return try typed_elems.toOwnedSlice(allocator);
}

/// array_new takes a u32 imm, so anything bigger can't be encoded.
/// reports and returns false if too big
pub fn checkArrayLen(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    len: i128,
    span: Span,
) !bool {
    if (len > max_array_len) {
        const message = try allocator.print(
            "bytecode instructions are a fixed 8 bytes and the array length lives in a 32-bit immediate, so the largest encodable length is {d}",
            .{max_array_len},
        );
        const notes = try allocator.dupe(IglotDiagnostic.Annotation, &.{.{ .note = .{
            .message = message,
        } }});

        try sema.reportError(allocator, .{
            .span = span,
            .kind = .{ .ArraySizeTooLarge = .{
                .found = len,
                .max = max_array_len,
            } },
            .annotations = notes,
        });
        return false;
    }
    return true;
}

fn makeNode(
    allocator: std.mem.Allocator,
    span: Span,
    ty: tt.SemaType,
    elems: []*typed_ast.TypedExpr,
) !*typed_ast.TypedExpr {
    const node = try allocator.create(typed_ast.TypedExpr);
    node.* = .{
        .span = span,
        .sem_type = ty,
        .kind = .{
            .array = .{
                .elements = elems,
                .sema_type = ty,
            },
        },
    };
    return node;
}
