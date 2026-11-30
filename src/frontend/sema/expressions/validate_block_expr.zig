const std = @import("std");
const tt = @import("../type_table.zig");
const ast = @import("../../parser/ast.zig");
const typed_ast = @import("../typed_ast.zig");
const cf = @import("../control_flow.zig");
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;

pub fn validateBlockExpression(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    b: *const ast.BlockExpression,
    expected_type: ?tt.SemaType,
) anyerror!?typed_ast.TypedBlockExpr {
    for (sema.block_expr_stack.items) |outer| {
        if (std.mem.eql(u8, outer.name, b.label.value)) {
            try sema.reportError(allocator, .{
                .span = b.label.span,
                .kind = .{ .DuplicateBlockLabel = .{ .name = b.label.value } },
            });
            return null;
        }
    }

    const idx = sema.block_expr_stack.items.len;
    try sema.block_expr_stack.append(allocator, .{
        .name = b.label.value,
        .expected_type = expected_type,
    });
    defer sema.block_expr_stack.shrinkRetainingCapacity(idx);

    const body = try sema.validateScopedStatement(allocator, &b.body) orelse return null;

    var poisoned = false;
    if (!cf.listNever(body.typed_stmts)) {
        try sema.reportError(allocator, .{
            .span = b.label.span,
            .kind = .BlockExprFallsThrough,
            .annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                .{ .note = .{ .message = "not all control-flow paths yield a value" } },
            }),
        });
        poisoned = true;
    }

    const ctx = sema.block_expr_stack.items[idx];

    // never let a block be typed noreturn, that's the type of the prop stmt, not the block
    const result_type: tt.SemaType = blk: {
        if (poisoned) break :blk .err;
        if (expected_type) |et| break :blk et;
        if (ctx.result_type) |rt| break :blk rt;

        // body never completes (escapes via outer prop/return) and nothing yielded here
        if (cf.listNever(body.typed_stmts)) break :blk .noreturn;
        try sema.reportError(allocator, .{ .span = b.label.span, .kind = .BlockExprNeverPropagate });
        break :blk .err;
    };

    return .{
        .name = b.label.value,
        .sema_type = result_type,
        .body = body,
        .span = b.span,
        .yields = ctx.yields,
    };
}
