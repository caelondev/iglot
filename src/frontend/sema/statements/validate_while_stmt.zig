const std = @import("std");
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;
const tt = @import("../type_table.zig");
const ast = @import("../../parser/ast.zig");
const typed_ast = @import("../typed_ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;

pub fn validateWhileStatement(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    w: *const ast.WhileStatement,
) anyerror!?typed_ast.TypedWhileStatement {
    sema.loop_depth += 1;
    defer sema.loop_depth -= 1;

    const cond = try sema.validateExpression(allocator, &w.condition, w.condition.span, null) orelse return null;

    if (!cond.sem_type.eql(.bool)) {
        try sema.reportError(allocator, .{
            .span = cond.span,
            .kind = .{
                .TypeMismatch = .{ .expected = .bool, .found = cond.sem_type },
            },
        });

        return null;
    }

    const body = try allocator.create(typed_ast.TypedStmt);
    body.* = try sema.validateStatement(allocator, w.body) orelse return null;
    return .{
        .body = body,
        .span = w.span,
        .condition = cond,
    };
}
