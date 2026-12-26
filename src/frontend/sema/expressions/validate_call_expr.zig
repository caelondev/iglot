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
const builtins = @import("../../../runtime/builtins.zig");
const member_expr = @import("validate_member_expr.zig");

const ResolvedCallee = struct {
    callee: *typed_ast.TypedExpr,
    callee_kind: ast.CallExpression.CalleeKind,
};

const MethodCallee = struct {
    resolved: ResolvedCallee,
    receiver: *typed_ast.TypedExpr,
};

const MethodResolution = union(enum) {
    not_method,
    failed,
    ok: MethodCallee,
};

pub fn validateCallExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    c: *const ast.CallExpression,
    span: Span,
) anyerror!?*typed_ast.TypedExpr {
    // `x.foo(...)` where foo is an impl method: the receiver (x) becomes arg 0
    var receiver: ?*typed_ast.TypedExpr = null;
    const resolved = switch (try resolveMethodCallee(sema, allocator, c)) {
        .not_method => blk: {
            const cl = try resolveCallee(sema, allocator, c);
            if (cl.callee.sem_type == .err) return null;
            break :blk cl;
        },
        .failed => return null,
        .ok => |mc| blk: {
            receiver = mc.receiver;
            break :blk mc.resolved;
        },
    };

    const callee_type = resolved.callee.sem_type;
    const callee_fn = if (callee_type == .function) callee_type.function else null;

    if (callee_fn == null and callee_type != .err) {
        try sema.reportError(allocator, .{
            .span = span,
            .kind = .{ .NonCallableCallee = .{ .callee_type = callee_type } },
        });

        return null;
    }

    // params the user writes exclude `self`, so arity errors stay in user terms
    const skip: usize = if (receiver != null) 1 else 0;
    const params: []const *tt.SemaType = if (callee_fn) |f| f.parameters[skip..] else &.{};

    if (callee_fn != null) {
        if (params.len > c.arguments.len) {
            try sema.reportError(allocator, .{
                .span = span,
                .kind = .{ .TooFewArguments = .{ .expected = params.len, .found = c.arguments.len } },
            });
        } else if (params.len < c.arguments.len) {
            try sema.reportError(allocator, .{
                .span = span,
                .kind = .{ .TooManyArguments = .{ .expected = params.len, .found = c.arguments.len } },
            });
        }
    }

    var args: std.ArrayList(*typed_ast.TypedExpr) = .empty;
    if (receiver) |r| try args.append(allocator, r);

    for (c.arguments, 0..) |a, i| {
        const expected: ?tt.SemaType = if (i < params.len) params[i].* else null;

        const arg = try sema.validateExpression(allocator, a, a.span, expected) orelse
            try poisonedExpr(allocator, a.span);

        if (expected) |param| {
            if (!param.accepts(arg.sem_type)) {
                try sema.reportError(allocator, .{
                    .span = arg.span,
                    .kind = .{ .TypeMismatch = .{ .expected = param, .found = arg.sem_type } },
                });
            }
        }

        try args.append(allocator, arg);
    }

    const return_type: tt.SemaType = if (callee_fn) |f| f.return_type.* else .err;

    const node = try allocator.create(typed_ast.TypedExpr);
    node.* = .{
        .span = span,
        .sem_type = return_type,
        .kind = .{
            .call = .{
                .callee = resolved.callee,
                .callee_kind = resolved.callee_kind,
                .arguments = try args.toOwnedSlice(allocator),
                .sema_type = return_type,
            },
        },
    };
    return node;
}

/// `value.method(...)`. `mod.func()` and `Type.func()` are left to the member expr
fn resolveMethodCallee(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    c: *const ast.CallExpression,
) anyerror!MethodResolution {
    if (c.callee_kind != .defined) return .not_method;

    const m = switch (c.callee.expr) {
        .member => |*m| m,
        else => return .not_method,
    };
    const prop = switch (m.property) {
        .ident => |p| p,
        else => return .not_method,
    };

    if (m.object.expr == .identifier) {
        const name = m.object.expr.identifier.value;
        if (sema.type_table.lookupIdentifier(name) == null and
            (sema.imports.contains(name) or sema.resolveTypeByName(name) != null))
            return .not_method;
    }

    const receiver = try sema.validateExpression(allocator, m.object, m.object.span, null) orelse return .failed;
    const recv_type = receiver.sem_type;
    if (recv_type == .err) return .failed;

    // a field holding a function keeps the old path
    if (recv_type == .@"struct" and recv_type.@"struct".name_index_map.contains(prop.value))
        return .not_method;

    const mangled = try sema.mangleMethod(allocator, recv_type, prop.value);
    const info = sema.methods.get(mangled) orelse {
        try sema.reportError(allocator, .{
            .span = prop.span,
            .kind = .{ .UnknownMethod = .{ .sem_type = recv_type, .name = prop.value } },
        });
        return .failed;
    };

    if (info.kind == .static) {
        try sema.reportError(allocator, .{
            .span = prop.span,
            .kind = .{ .StaticMethodOnValue = .{ .name = prop.value } },
        });
        return .failed;
    }

    const entry = info.module.values.get(info.mangled_name).?;
    const callee = try allocator.create(typed_ast.TypedExpr);
    callee.* = .{
        .span = prop.span,
        .sem_type = entry.sem_type,
        .place = .value,
        .kind = .{ .module_ref = .{
            .module_id = info.module.id,
            .name = info.mangled_name,
        } },
    };

    return .{ .ok = .{
        .resolved = .{ .callee = callee, .callee_kind = .defined },
        .receiver = receiver,
    } };
}

fn resolveCallee(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    c: *const ast.CallExpression,
) anyerror!ResolvedCallee {
    switch (c.callee_kind) {
        .defined => {
            const callee = try sema.validateExpression(allocator, c.callee, c.callee.span, null) orelse
                try poisonedExpr(allocator, c.callee.span);
            return .{ .callee = callee, .callee_kind = .defined };
        },
        .builtin => {
            const name = switch (c.callee.expr) {
                .identifier => |i| i.value,
                else => unreachable,
            };

            const idx = builtins.lookupBuiltin(name) orelse {
                try sema.reportError(allocator, .{
                    .span = c.callee.span,
                    .kind = .{ .UndefinedBuiltin = .{ .identifier = name } },
                });
                return .{ .callee = try poisonedExpr(allocator, c.callee.span), .callee_kind = .builtin };
            };
            const builtin_fn = try builtins.table[idx].semaType(allocator);

            const node = try allocator.create(typed_ast.TypedExpr);
            node.* = .{
                .span = c.callee.span,
                .sem_type = .{ .function = builtin_fn.function },
                .kind = .{ .identifier = .{ .value = name, .mutability = .function } },
            };
            return .{ .callee = node, .callee_kind = .builtin };
        },
    }
}

fn poisonedExpr(allocator: std.mem.Allocator, span: Span) !*typed_ast.TypedExpr {
    const node = try allocator.create(typed_ast.TypedExpr);
    node.* = .{
        .span = span,
        .sem_type = .err,
        .kind = .{ .identifier = .{ .value = "<error>", .mutability = .constant } },
    };
    return node;
}
