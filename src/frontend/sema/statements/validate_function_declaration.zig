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
const cf = @import("../control_flow.zig");
const ast = @import("../../parser/ast.zig");
const typed_ast = @import("../typed_ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;

pub fn validateFunctionDeclaration(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    f: *const ast.FunctionDeclarationStatement,
) anyerror!?typed_ast.TypedFunctionDeclarationStatement {
    // NOTE: the hoist pass already declared this function with its full type,
    // duplicate names are reported there. we just read the type back.

    // templates get checked per instantiation. null here means skip, not error
    if (f.generics.len > 0) return null;

    const declared = sema.type_table.lookupIdentifier(f.identifier.value) orelse return null;
    const fn_type = switch (declared.sem_type) {
        .function => |ft| ft,
        else => return null,
    };

    return try validateFunctionBody(sema, allocator, f, fn_type);
}

pub fn validateFunctionBody(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    f: *const ast.FunctionDeclarationStatement,
    fn_type: tt.SemaType.Function,
) anyerror!?typed_ast.TypedFunctionDeclarationStatement {
    const ret_sem_type: tt.SemaType = fn_type.return_type.*;

    const prev_ctx = sema.current_function_ctx;
    sema.current_function_ctx = .{ .return_type = ret_sem_type };
    defer sema.current_function_ctx = prev_ctx;

    try sema.type_table.enterScope(allocator);
    defer sema.type_table.leaveScope(allocator);

    var params = try allocator.alloc(typed_ast.TypedFunctionParameter, f.parameters.len);
    for (f.parameters, 0..) |param, i| {
        const param_sem_type: tt.SemaType = fn_type.parameters[i].*;

        try sema.type_table.declareIdentifier(allocator, param.identifier.value, .{
            .span = param.span,
            .sem_type = param_sem_type,
            .mutability = param.param_type.mutability,
        });

        params[i] = .{
            .identifier = param.identifier,
            .param_type = param_sem_type,
            .span = param.span,
        };
    }

    const body = try sema.validateBlockStatement(allocator, &f.body) orelse return null;

    if (ret_sem_type != .void) {
        if (!cf.stmtNever(&.{ .block = body })) {
            try sema.reportError(allocator, .{
                .span = f.span,
                .kind = .{
                    .MissingReturn = .{
                        .name = f.identifier.value,
                    },
                },
                .annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                    .{ .note = .{ .message = "not all control-flow paths returns a value" } },
                }),
            });
        }
    }

    return .{
        .identifier = f.identifier,
        .parameters = params,
        .body = body,
        .return_type = ret_sem_type,
        .span = f.span,
    };
}
