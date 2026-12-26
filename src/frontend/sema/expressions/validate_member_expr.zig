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

pub fn validateMemberExpr(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    m: *const ast.MemberExpression,
    span: Span,
) anyerror!?*typed_ast.TypedExpr {
    switch (try sema.resolveTypeMember(allocator, m, span)) {
        .not_type => {},
        .failed => return null,
        .ok => |node| return node,
    }

    const obj = try sema.validateExpression(allocator, m.object, m.object.span, null) orelse return null;
    const place: typed_ast.Place = switch (obj.place) {
        .value => .value,
        .place => |p| .{
            .place = .{
                .mutability = p.mutability,
                .root = p.root,
                .projected = true,
            },
        },
    };

    if (m.property == .null_unwrap) {
        if (obj.sem_type == .err) return null;
        if (obj.sem_type == .null) {
            try sema.reportError(allocator, .{
                .span = span,
                .severity = .warning,
                .kind = .NullUnwrapOfNull,
            });
        }
        if (obj.sem_type != .nullable and obj.sem_type != .null) {
            const st = try allocator.create(tt.SemaType);
            st.* = obj.sem_type;
            try sema.reportError(allocator, .{
                .span = span,
                .kind = .{
                    .TypeMismatch = .{
                        .expected = .{ .nullable = st },
                        .found = obj.sem_type,
                    },
                },
            });

            return null;
        }

        const node = try allocator.create(typed_ast.TypedExpr);
        node.* = .{
            .kind = .{ .null_unwrap = .{ .left = obj } },
            .span = span,
            .place = place,
            .sem_type = if (obj.sem_type == .null) obj.sem_type else obj.sem_type.nullable.*,
        };
        return node;
    }

    if (try isBuiltinMember(allocator, obj, m, span)) |mem| return mem;

    const struct_type: *tt.SemaType.Struct = switch (obj.sem_type) {
        .@"struct" => |s| s,
        .err => return null,
        else => {
            try sema.reportError(allocator, .{
                .kind = .{
                    .NonStructAccess = .{
                        .sem_type = obj.sem_type,
                    },
                },
                .span = obj.span,
            });
            return null;
        },
    };

    const field_idx = struct_type.name_index_map.get(m.property.ident.value) orelse {
        try sema.reportError(allocator, .{
            .kind = .{ .UnknownField = .{ .name = m.property.ident.value, .struct_name = struct_type.name } },
            .span = obj.span,
        });
        return null;
    };

    const field = struct_type.fields[field_idx];
    const result = try allocator.create(typed_ast.TypedExpr);

    result.* = .{
        .kind = .{ .member = .{
            .object = obj,
            .property = .{
                .value = field.name,
                .mutability = field.mutability,
            },
        } },
        .span = span,
        .place = place,
        .sem_type = field.sema_type.*,
    };

    return result;
}

fn isBuiltinMember(
    allocator: std.mem.Allocator,
    obj: *typed_ast.TypedExpr,
    m: *const ast.MemberExpression,
    span: Span,
) !?*typed_ast.TypedExpr {
    switch (obj.sem_type) {
        .array => {
            if (std.meta.stringToEnum(typed_ast.BuiltinMember, m.property.ident.value)) |member| {
                switch (member) {
                    .count => switch (obj.sem_type.array.size) {
                        .dynamic, .known => {},
                        .unknown => return null,
                        .infer, .unbounded => std.debug.panic("array.count: unresolved size", .{}),
                    },
                }

                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .kind = .{ .builtin_member = .{ .object = obj, .member = member } },
                    .span = span,
                    .place = .value,
                    .sem_type = .int,
                };
                return node;
            }

            return null;
        },
        .string => {
            if (std.meta.stringToEnum(typed_ast.BuiltinMember, m.property.ident.value)) |member| {
                switch (member) {
                    .count => {},
                }

                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .kind = .{ .builtin_member = .{ .object = obj, .member = member } },
                    .span = span,
                    .place = .value,
                    .sem_type = .int,
                };
                return node;
            }

            return null;
        },

        .char,
        .@"struct",
        .any,
        .bool,
        .constant,
        .double,
        .err,
        .float,
        .function,
        .generic_function,
        .int,
        .noreturn,
        .null,
        .nullable,
        .number,
        .void,
        .wideint,
        => return null,
    }
}
