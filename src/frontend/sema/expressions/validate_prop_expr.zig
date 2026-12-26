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
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;

pub fn validatePropExpression(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    p: *const ast.PropagateExpression,
) anyerror!?typed_ast.TypedPropExpr {
    if (sema.block_expr_stack.items.len == 0) {
        try sema.reportError(allocator, .{ .span = p.span, .kind = .IllegalPropagation });
        return null;
    }

    const target_idx = findLabel(sema, p.label.value) orelse {
        try sema.reportError(allocator, .{
            .span = p.label.span,
            .kind = .{ .UndefinedBlockLabel = .{ .name = p.label.value } },
        });
        return null;
    };

    const hint_ctx = sema.block_expr_stack.items[target_idx];
    const raw_hint = hint_ctx.expected_type orelse hint_ctx.result_type;
    // ?double block: literals should adopt double, not stay int
    const hint: ?tt.SemaType = if (raw_hint) |h| switch (h) {
        .nullable => |payload| payload.*,
        else => h,
    } else null;

    const value = try sema.validateExpression(allocator, p.value, p.value.span, hint) orelse return null;
    const value_type = value.sem_type;

    if (value_type == .void) {
        try sema.reportError(allocator, .{
            .span = p.value.span,
            .kind = .{ .TypeMismatch = .{ .expected = .any, .found = value_type } },
        });
        return null;
    }

    if (value_type == .noreturn) {
        return .{ .label = p.label.value, .value = value, .sema_type = value_type, .span = p.span };
    }

    // re-take after validateExpression, nested blocks can realloc the stack
    const ctx = &sema.block_expr_stack.items[target_idx];
    const target = ctx.expected_type orelse ctx.result_type;
    if (target) |t| {
        if (!t.accepts(value_type)) {
            try sema.reportError(allocator, .{
                .span = p.value.span,
                .kind = .{ .TypeMismatch = .{ .expected = t, .found = value_type } },
            });
            return null;
        }
    } else {
        ctx.result_type = value_type;
    }

    ctx.yields = true;

    return .{ .label = p.label.value, .value = value, .sema_type = value_type, .span = p.span };
}

fn findLabel(sema: *IglotSemanticAnalyzer, name: []const u8) ?usize {
    var i = sema.block_expr_stack.items.len;
    while (i > 0) {
        i -= 1;
        if (std.mem.eql(u8, sema.block_expr_stack.items[i].name, name)) return i;
    }
    return null;
}
