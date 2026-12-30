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
const Span = @import("../../lexer/tokens.zig").Span;
const IglotSemanticAnalyzer = @import("../sema.zig").IglotSemanticAnalyzer;
const generics = @import("../generics.zig");

pub fn validateGenericInstExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    g: *const ast.GenericInstance,
) anyerror!?*typed_ast.TypedExpr {
    var module_id: u32 = undefined;
    const lhs: *tt.TypeEntry = switch (g.callee.expr) {
        .identifier => |i| blk: {
            const e = sema.type_table.lookupIdentifier(i.value) orelse {
                try sema.reportError(allocator, .{
                    .span = g.callee.span,
                    .kind = .{ .UndefinedIdentifier = .{ .identifier = i.value } },
                });
                return null;
            };
            module_id = sema.current_module.?.id;
            break :blk e;
        },
        .member => |m| blk: {
            switch (try sema.lookupModuleEntry(allocator, &m, m.object.span)) {
                .failed => return null,
                .not_module => {
                    try sema.reportError(allocator, .{
                        .span = m.object.span,
                        .kind = .{ .NotGeneric = .{ .kind = null } },
                    });
                    return null;
                },
                .ok => |payload| {
                    module_id = payload.module.id;
                    break :blk payload.entry;
                },
            }
        },
        else => {
            try sema.reportError(allocator, .{
                .span = g.callee.span,
                .kind = .{ .NotGeneric = .{ .kind = null } },
            });
            return null;
        },
    };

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
