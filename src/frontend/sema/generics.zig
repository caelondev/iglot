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
const tt = @import("type_table.zig");
const ast = @import("../parser/ast.zig");
const IglotSemanticAnalyzer = @import("sema.zig").IglotSemanticAnalyzer;

const validateFunctionBody = @import("statements/validate_function_declaration.zig").validateFunctionBody;

pub const GenericInstance = struct {
    mangled_name: []const u8,
    fn_type: tt.SemaType.Function,
};

pub fn instantiate(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    decl: *const ast.FunctionDeclarationStatement,
    module_id: u32,
    type_args: []const tt.SemaType,
) !?*GenericInstance {
    for (type_args) |t| if (t == .err) return null;
    const mangled_name = try mangleSigniture(allocator, decl.identifier.value, type_args);
    const key = try instanceKey(allocator, mangled_name, module_id);

    if (sema.generic_instances.get(key)) |hit| return hit;

    const target = sema.modules.get(module_id).?;
    const ctx = try sema.swapToModule(allocator, target);
    defer sema.returnModule(allocator, ctx);

    try sema.type_table.enterScope(allocator);
    defer sema.type_table.leaveScope(allocator);

    for (type_args, decl.generics) |t, g| {
        try sema.type_table.declareType(allocator, g.value, .{
            .sem_type = t,
            .span = g.span,
            .mutability = .mutable,
        });
    }

    const fn_type = try sema.functionSemType(allocator, decl) orelse return null;
    const instance = try allocator.create(GenericInstance);
    instance.* = .{
        .mangled_name = mangled_name,
        .fn_type = fn_type.function,
    };

    // cached before the body is checked, so a recursive call hits the cache
    try sema.generic_instances.put(allocator, key, instance);

    var typed = try validateFunctionBody(sema, allocator, decl, fn_type.function) orelse return null;
    typed.identifier.value = mangled_name;
    try target.body.append(allocator, .{ .function_decl = typed });

    return instance;
}

pub fn mangleSigniture(allocator: std.mem.Allocator, name: []const u8, type_args: []const tt.SemaType) ![]const u8 {
    var aw: std.Io.Writer.Allocating = .init(allocator);
    const writer = &aw.writer;

    try writer.print("{s}", .{name});
    for (type_args) |t| {
        try writer.print("${f}", .{t});
    }

    return try aw.toOwnedSlice();
}

pub fn instanceKey(allocator: std.mem.Allocator, mangled_name: []const u8, module_id: u32) ![]const u8 {
    return try allocator.print("m{d}__{s}", .{ module_id, mangled_name });
}
