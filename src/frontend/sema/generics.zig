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
const typed_ast = @import("typed_ast.zig");
const IglotSemanticAnalyzer = @import("sema.zig").IglotSemanticAnalyzer;

const functionSemType = IglotSemanticAnalyzer.functionSemType;
const validateFunctionBody = @import("statements/validate_function_declaration.zig").validateFunctionBody;

pub const Instance = struct {
    mangled_name: []const u8,
    fn_type: tt.SemaType.Function,
};

pub const InstancedFunction = struct {
    module_id: u32,
    func: typed_ast.TypedFunctionDeclarationStatement,
};

/// declares each generic as a type bound to its concrete type, resolves the
/// signature, checks the body, and queues the typed fn for the IR builder.
/// the caller must already have checked type_args.len == decl.generics.len.
pub fn instantiate(
    sema: *IglotSemanticAnalyzer,
    allocator: std.mem.Allocator,
    g: *const tt.SemaType.GenericFunction,
    type_args: []tt.SemaType,
) !?Instance {
    const decl = g.decl;
    std.debug.assert(type_args.len == decl.generics.len);

    for (type_args) |t| if (t == .err) return null;

    const name = try mangleGenericName(allocator, decl.identifier.value, type_args);
    const key = try allocator.print("m{d}__{s}", .{ g.module_id, name });
    if (sema.instances.get(key)) |hit| return hit;

    const target = sema.modules.get(g.module_id).?;
    const ctx = try sema.swapToModule(allocator, target);
    defer sema.returnModule(allocator, ctx);

    for (type_args, decl.generics) |t, gen| {
        try sema.type_table.declareType(allocator, gen.value, .{
            .span = gen.span,
            .sem_type = t,
            .mutability = .mutable,
        });
    }

    const fn_type = try functionSemType(sema, allocator, decl) orelse return null;
    const inst: Instance = .{
        .mangled_name = name,
        .fn_type = fn_type.function,
    };
    try sema.instances.put(allocator, key, inst);

    var typed = try validateFunctionBody(sema, allocator, decl, fn_type.function) orelse return null;
    typed.identifier.value = name;
    try sema.instantiated.append(allocator, .{ .func = typed, .module_id = sema.current_module.?.id });

    return inst;
}

fn mangleGenericName(
    allocator: std.mem.Allocator,
    name: []const u8,
    type_args: []tt.SemaType,
) ![]const u8 {
    var aw: std.Io.Writer.Allocating = .init(allocator);
    errdefer aw.deinit();

    const writer = &aw.writer;

    try writer.writeAll(name);
    for (type_args) |t| {
        try writer.writeAll("$");
        try mangleType(writer, t);
    }

    return aw.toOwnedSlice();
}

fn mangleType(w: *std.Io.Writer, t: tt.SemaType) std.Io.Writer.Error!void {
    switch (t) {
        .string => try w.writeAll("string"),
        .char => try w.writeAll("char"),
        .int => try w.writeAll("int"),
        .wideint => try w.writeAll("wideint"),
        .float => try w.writeAll("float"),
        .double => try w.writeAll("double"),
        .bool => try w.writeAll("bool"),
        .void => try w.writeAll("void"),
        .noreturn => try w.writeAll("noreturn"),
        .any => try w.writeAll("any"),
        .null => try w.writeAll("null"),
        .nullable => |n| {
            try w.writeAll("?_");
            try mangleType(w, n.*);
        },
        .constant => |c| {
            try w.writeAll("const_");
            try mangleType(w, c.*);
        },
        .array => |a| {
            switch (a.size) {
                .known => |n| try w.print("arr{d}_", .{n}),
                .dynamic => try w.writeAll("dyn_"),
                .infer, .unknown, .unbounded => try w.writeAll("arr_"),
            }

            try mangleType(w, a.element_type.*);
        },
        .function => |f| {
            try w.writeAll("fn");
            for (f.parameters) |p| {
                try w.writeAll("_");
                try mangleType(w, p.*);
            }
            try w.writeAll("_rets_");
            try mangleType(w, f.return_type.*);
        },
        .@"struct" => |s| {
            try w.writeAll(s.name);
            // same name from two modules must not collide. builtins keep maxInt
            if (s.module_id != std.math.maxInt(u32)) try w.print("_{d}", .{s.module_id});
        },
        .generic_function, .err, .number => unreachable,
    }
}
