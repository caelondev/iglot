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

const IterableInfo = struct {
    kind: typed_ast.IterableKind,
    element_type: tt.SemaType,
};

pub fn validateForStatement(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    f: *const ast.ForStatement,
) anyerror!?typed_ast.TypedForStatement {
    var ok = true;
    var value_type: tt.SemaType = .err;
    var iterable: typed_ast.TypedForIterable = undefined;

    switch (f.iterable) {
        .range => |*r| {
            const start = try sema.validateExpression(allocator, &r.start, f.span, null);
            const end = try sema.validateExpression(allocator, &r.end, f.span, null);

            if (start == null or end == null) {
                ok = false;
            } else {
                for ([_]*typed_ast.TypedExpr{ start.?, end.? }) |bound| {
                    if (bound.sem_type == .err) {
                        ok = false;
                    } else if (bound.sem_type != .int) {
                        try sema.reportError(allocator, .{
                            .span = bound.span,
                            .kind = .{ .TypeMismatch = .{ .expected = .int, .found = bound.sem_type } },
                        });
                        ok = false;
                    }
                }
            }

            if (f.index) |idx| {
                try sema.reportError(allocator, .{
                    .span = idx.span,
                    .kind = .ForRangeTakesOneVariable,
                });
                ok = false;
            }

            if (ok) {
                value_type = .int;
                iterable = .{
                    .range = .{
                        .start = start.?,
                        .end = end.?,
                        .inclusive = r.inclusive,
                    },
                };
            }
        },
        .expr => |*e| {
            const obj = try sema.validateExpression(allocator, e, e.span, null);
            if (obj == null or obj.?.sem_type == .err) {
                ok = false;
            } else {
                // traverse all the `const` wrappers
                var t = obj.?.sem_type;
                while (t == .constant) t = t.constant.*;

                if (getIterableInfo(t)) |i| {
                    value_type = i.element_type;
                    iterable = .{ .collection = .{ .kind = i.kind, .value = obj.? } };
                } else {
                    try sema.reportError(allocator, .{
                        .span = obj.?.span,
                        .kind = .{ .NotIterable = .{ .sem_type = obj.?.sem_type } },
                    });
                    ok = false;
                }
            }
        },
    }

    sema.loop_depth += 1;
    try sema.type_table.enterScope(allocator);
    defer {
        sema.loop_depth -= 1;
        sema.type_table.leaveScope(allocator);
    }

    if (f.index) |i| {
        try sema.type_table.declareIdentifier(allocator, i.value, .{
            .sem_type = .int,
            .mutability = .constant,
            .span = i.span,
        });
    }

    if (f.index) |idx| {
        if (std.mem.eql(u8, idx.value, f.value.value)) {
            try sema.reportError(allocator, .{
                .span = f.value.span,
                .kind = .{ .IdentifierAlreadyExist = .{ .identifier = f.value.value } },
            });
            ok = false;
        }
    }

    try sema.type_table.declareIdentifier(allocator, f.value.value, .{
        .span = f.value.span,
        .sem_type = if (ok) value_type else .err,
        .mutability = .constant,
    });

    const typed_body = try sema.validateStatement(allocator, f.body);

    if (!ok or typed_body == null) return null;

    const body = try allocator.create(typed_ast.TypedStmt);
    body.* = typed_body.?;

    return .{
        .index = f.index,
        .value = f.value,
        .value_type = value_type,
        .iterable = iterable,
        .body = body,
        .span = f.span,
    };
}

fn getIterableInfo(t: tt.SemaType) ?IterableInfo {
    return switch (t) {
        .array => |a| .{ .kind = .array, .element_type = a.element_type.* },
        .string => .{ .kind = .string, .element_type = .char },

        .constant,
        .bool,
        .function,
        .int,
        .@"struct",
        .any,
        .char,
        .double,
        .err,
        .float,
        .noreturn,
        .null,
        .nullable,
        .number,
        .void,
        .wideint,
        .generic_function,
        => null,
    };
}
