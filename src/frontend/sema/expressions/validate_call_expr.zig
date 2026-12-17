const std = @import("std");
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;
const tt = @import("../type_table.zig");
const ast = @import("../../parser/ast.zig");
const typed_ast = @import("../typed_ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;
const builtins = @import("../../../runtime/builtins.zig");

const ResolvedCallee = struct {
    callee: *typed_ast.TypedExpr,
    callee_kind: ast.CallExpression.CalleeKind,
};

pub fn validateCallExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    c: *const ast.CallExpression,
    span: Span,
) anyerror!?*typed_ast.TypedExpr {
    const resolved = try resolveCallee(sema, allocator, c);
    const callee_type = resolved.callee.sem_type;
    const callee_fn = if (callee_type == .function) callee_type.function else null;

    if (callee_fn == null and callee_type != .err) {
        try sema.reportError(allocator, .{
            .span = span,
            .kind = .{ .NonCallableCallee = .{ .callee_type = callee_type } },
        });
    }

    const params: []const *tt.SemaType = if (callee_fn) |f| f.parameters else &.{};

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
