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
const builtins = @import("../../../runtime/builtins.zig");
const generics = @import("../generics.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;

const ResolvedCallee = struct {
    callee: *typed_ast.TypedExpr,
    callee_kind: ast.CallExpression.CalleeKind,
};

pub fn validateGenericInstExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    g: *const ast.GenericInstance,
    span: Span,
) anyerror!?*typed_ast.TypedExpr {
    switch (g.callee.expr) {
        .identifier, .member => {},
        else => {
            try sema.reportError(allocator, .{
                .kind = .NotAGenericFunction,
                .span = g.callee.span,
            });
            return null;
        },
    }

    const prev = sema.allow_template;
    sema.allow_template = true;
    const inner = try sema.validateExpression(allocator, g.callee, g.callee.span, null);
    sema.allow_template = prev;
    const callee = inner orelse return null;

    const gf = switch (callee.sem_type) {
        .generic_function => |gf| gf,
        .err => return null,
        else => {
            try sema.reportError(allocator, .{
                .kind = .NotAGenericFunction,
                .span = g.callee.span,
            });
            return null;
        },
    };

    if (g.type_args.len != gf.decl.generics.len) {
        try sema.reportError(allocator, .{
            .kind = .{
                .GenericArgCountMismatch = .{
                    .name = gf.decl.identifier.value,
                    .expected = gf.decl.generics.len,
                    .found = g.type_args.len,
                },
            },
            .span = g.callee.span,
        });
        return null;
    }

    const resolved = try allocator.alloc(tt.SemaType, g.type_args.len);
    for (g.type_args, 0..) |te, i| {
        const t = try tt.SemaType.fromTypeExpression(sema, allocator, te) orelse return null;
        if (try t.rejectInvalidStorage(sema, allocator, te.span, "a type argument")) return null;
        resolved[i] = t;
    }

    const inst = try generics.instantiate(sema, allocator, &gf, resolved) orelse return null;

    const node = try allocator.create(typed_ast.TypedExpr);
    node.* = callee.*;
    node.span = span;
    node.sem_type = .{ .function = inst.fn_type };

    switch (node.kind) {
        .module_ref => |*r| r.name = inst.mangled_name,
        .identifier => |*id| id.value = inst.mangled_name,
        else => unreachable,
    }

    return node;
}
