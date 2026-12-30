const std = @import("std");
const tt = @import("../type_table.zig");
const ast = @import("../../parser/ast.zig");
const typed_ast = @import("../typed_ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;
const generics = @import("../generics.zig");

pub fn validateGenericInstExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    g: *const ast.GenericInstance,
) anyerror!?*typed_ast.TypedExpr {
    const lhs: *tt.TypeEntry = switch (g.callee.expr) {
        .identifier => |i| sema.type_table.lookupIdentifier(i.value) orelse {
            try sema.reportError(allocator, .{
                .span = g.callee.span,
                .kind = .{ .UndefinedIdentifier = .{ .identifier = i.value } },
            });
            return null;
        },
        else => {
            try sema.reportError(allocator, .{
                .span = g.callee.span,
                .kind = .{ .NotGeneric = .{ .kind = null } },
            });
            return null;
        },
    };
    // top-level fns are the only templates, so they're always in the current module
    const module_id = sema.current_module.?.id;

    // functionDecl() is only set for fns, so a variable lands here too
    const decl = lhs.functionDecl() orelse {
        try sema.reportError(allocator, .{
            .span = g.callee.span,
            .kind = .{ .NotGeneric = .{ .kind = lhs.sem_type } },
        });
        return null;
    };
    if (decl.generics.len == 0) {
        try sema.reportError(allocator, .{
            .span = g.callee.span,
            .kind = .{ .NotGeneric = .{ .kind = lhs.sem_type } },
        });
        return null;
    }

    if (decl.generics.len != g.type_args.len) {
        try sema.reportError(allocator, .{
            .span = g.callee.span,
            .kind = .{ .GenericArgCountMismatch = .{
                .name = decl.identifier.value,
                .expected = decl.generics.len,
                .found = g.type_args.len,
            } },
        });
        return null;
    }

    // resolved here, in the caller's scope, before instantiate swaps modules
    const args = try allocator.alloc(tt.SemaType, g.type_args.len);
    for (g.type_args, 0..) |te, i| {
        const t = try tt.SemaType.fromTypeExpression(sema, allocator, te) orelse return null;
        if (try t.rejectInvalidStorage(sema, allocator, te.span, "a type argument")) return null;
        args[i] = t;
    }

    const inst = try generics.instantiate(sema, allocator, decl, module_id, args) orelse return null;

    const node = try allocator.create(typed_ast.TypedExpr);
    node.* = .{
        .span = g.callee.span,
        .sem_type = .{ .function = inst.fn_type },
        .kind = .{ .module_ref = .{
            .module_id = module_id,
            .name = inst.mangled_name,
        } },
    };
    return node;
}
