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

pub fn validateVariableDeclaration(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    v: *const ast.VariableDeclarationStatement,
) anyerror!?typed_ast.TypedVariableDeclaration {
    const mutability: ast.TypeExpression.Mutability = if (v.type) |t| t.mutability else .mutable;

    if (sema.type_table.lookupCurrentScope(v.identifier.value)) |i| {
        const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
            .{ .note = .{ .message = "identifier declared here", .span = i.span } },
        });

        try sema.reportError(allocator, .{
            .span = v.span,
            .severity = .err,
            .kind = .{ .IdentifierAlreadyExist = .{ .identifier = v.identifier.value } },
            .annotations = if (i.is_builtin) &.{} else annotations,
        });
        return null;
    }

    var var_type: ?tt.SemaType = null;

    if (v.type) |t| {
        var_type = try tt.SemaType.fromTypeExpression(sema, allocator, t) orelse {
            try declare(sema, allocator, v, .err, mutability);
            return null;
        };

        if (var_type.? == .void) {
            try reportVoidStorage(sema, allocator, v, t.span);
            try declare(sema, allocator, v, .err, mutability);
            return null;
        }
    }

    const value = try sema.validateExpression(
        allocator,
        v.value,
        v.value.span,
        var_type,
    ) orelse {
        // still declare so errors won't cascade
        try declare(sema, allocator, v, var_type orelse .err, mutability);
        return null;
    };

    if (value.sem_type == .void) {
        try reportVoidStorage(sema, allocator, v, v.value.span);
        try declare(sema, allocator, v, .err, mutability);
        return null;
    }

    if (var_type) |vtype| {
        if (!vtype.accepts(value.sem_type)) {
            try sema.reportError(allocator, .{
                .span = v.value.span,
                .severity = .err,
                .kind = .{ .TypeMismatch = .{ .expected = vtype, .found = value.sem_type } },
            });

            // preserve the declared type during error recovery
            try declare(sema, allocator, v, vtype, mutability);
            return null;
        }
    }

    const resolved_type = var_type orelse value.sem_type;
    try declare(sema, allocator, v, resolved_type, mutability);

    return .{
        .identifier = v.identifier,
        .sema_type = resolved_type,
        .value = value,
    };
}

fn declare(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    v: *const ast.VariableDeclarationStatement,
    sem_type: tt.SemaType,
    mutability: ast.TypeExpression.Mutability,
) !void {
    try sema.type_table.declareIdentifier(allocator, v.identifier.value, .{
        .span = v.span,
        .sem_type = sem_type,
        .mutability = mutability,
        .context = if (mutability == .constant and sem_type != .err) .{ .constant_init = v.value } else null,
    });
}

fn reportVoidStorage(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    v: *const ast.VariableDeclarationStatement,
    span: Span,
) !void {
    try sema.reportError(allocator, .{
        .span = span,
        .severity = .err,
        .kind = .{ .VoidValueStorage = .{ .identifier = v.identifier.value } },
    });
}
