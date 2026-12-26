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

pub fn validateStructDeclaration(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    s: *const ast.StructDeclarationStatement,
) anyerror!?typed_ast.TypedStructDeclarationStatement {
    // NOTE: the hoist pass already declared this struct (and reported
    // duplicates), so we only look it up and fill in the fields here.
    const existing = sema.type_table.lookupTypeCurrentScope(s.name.value) orelse return null;

    // on a duplicate, the entry belongs to the first declaration. don't fill
    // its fields from this one's body.
    if (!std.meta.eql(existing.span, s.span)) return null;

    const decl = switch (existing.sem_type) {
        .@"struct" => |d| d,
        else => return null,
    };

    var had_error = false;

    const typed_fields = try validateFields(sema, allocator, s.fields, &decl.name_index_map, &had_error);
    decl.fields = typed_fields;

    var seen: std.ArrayList(*const tt.SemaType.Struct) = .empty;
    for (typed_fields) |f| {
        if (try containsByValue(f.sema_type.*, decl, &seen, allocator)) {
            try sema.reportError(allocator, .{
                .span = f.span,
                .kind = .{ .RecursiveStruct = .{ .name = s.name.value } },
            });
            had_error = true;
            break;
        }
    }

    if (had_error) return null;

    return .{
        .name = s.name,
        .fields = typed_fields,
    };
}

/// resolves every field and fills `name_index_map` (field name -> index).
/// keeps going after an error so all of them get reported in one pass.
/// duplicates are skipped so the indices stay dense and match `fields`.
fn validateFields(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    fields: []ast.StructDeclarationStatement.StructField,
    name_index_map: *std.StringHashMap(u32),
    had_error: *bool,
) ![]tt.SemaType.Struct.Field {
    var t_fields: std.ArrayList(tt.SemaType.Struct.Field) = .empty;

    for (fields, 0..) |f, ast_index| {
        const gop = try name_index_map.getOrPut(f.name.value);

        if (gop.found_existing) {
            const first = fields[findFirst(fields, f.name.value, ast_index)];
            const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                .{ .note = .{
                    .message = "first declared here",
                    .span = first.name.span,
                } },
            });

            try sema.reportError(allocator, .{
                .span = f.name.span,
                .kind = .{ .DuplicateField = .{ .name = f.name.value } },
                .annotations = annotations,
            });

            had_error.* = true;
            continue;
        }

        gop.value_ptr.* = @intCast(t_fields.items.len);

        var s_type = try tt.SemaType.fromTypeExpression(sema, allocator, f.type_expr) orelse blk: {
            had_error.* = true;
            break :blk .err;
        };

        if (try s_type.rejectInvalidStorage(sema, allocator, f.type_expr.span, "a struct field type")) {
            had_error.* = true;
            s_type = .err;
        }

        const s_type_ptr = try allocator.create(tt.SemaType);
        s_type_ptr.* = s_type;
        try t_fields.append(allocator, .{
            .name = f.name.value,
            .sema_type = s_type_ptr,
            .mutability = f.type_expr.mutability,
            .span = f.name.span,
        });
    }

    return try t_fields.toOwnedSlice(allocator);
}

/// true if `target` can be reached from `t` without passing through a
/// nullable. a struct that contains itself that way has no valid value.
fn containsByValue(t: tt.SemaType, target: *const tt.SemaType.Struct, seen: *std.ArrayList(*const tt.SemaType.Struct), allocator: std.mem.Allocator) !bool {
    switch (t) {
        .@"struct" => |s| {
            if (s == target) return true;
            for (seen.items) |v| if (v == s) return false;
            try seen.append(allocator, s);
            for (s.fields) |f| {
                if (try containsByValue(f.sema_type.*, target, seen, allocator)) return true;
            }
            return false;
        },
        .constant => |c| return containsByValue(c.*, target, seen, allocator),
        .array => |a| return containsByValue(a.element_type.*, target, seen, allocator),

        .nullable,
        .null,
        .any,
        .bool,
        .char,
        .double,
        .err,
        .float,
        .function,
        .int,
        .number,
        .noreturn,
        .string,
        .void,
        .wideint,
        .generic_function,
        => return false,
    }
}

/// index of the first ast field named `name`, searching before `limit`.
fn findFirst(
    fields: []ast.StructDeclarationStatement.StructField,
    name: []const u8,
    limit: usize,
) usize {
    for (fields[0..limit], 0..) |f, i| {
        if (std.mem.eql(u8, f.name.value, name)) return i;
    }
    return limit;
}
