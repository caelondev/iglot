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
const Function = @import("function.zig").Function;
const Params = @import("function.zig").Params;
const inst = @import("instruction.zig");
const tt = @import("../../frontend/sema/type_table.zig");

pub const StructDesc = struct {
    name: []const u8,
    field_names: []const []const u8,
};

pub const SourceFile = struct {
    id: u32,
    name: []const u8,
    path: []const u8,
    source: []const u8,
};

pub const Module = struct {
    functions: std.ArrayListUnmanaged(*Function),
    function_names: std.StringHashMapUnmanaged(u32),
    globals: std.ArrayList(inst.Global),
    files: std.ArrayList(SourceFile) = .empty,
    struct_descs: std.ArrayList(StructDesc) = .empty,
    next_function_id: u32,

    pub fn init() Module {
        return .{
            .functions = .empty,
            .globals = .empty,
            .function_names = .empty,
            .next_function_id = 0,
        };
    }

    pub fn deinit(self: *Module, allocator: std.mem.Allocator) void {
        for (self.functions.items) |function| {
            allocator.destroy(function);
        }

        self.functions.deinit(allocator);
        self.function_names.deinit(allocator);
        self.struct_descs.deinit(allocator);
        self.globals.deinit(allocator);
    }

    pub fn getFunction(self: *Module, ref: inst.FunctionRef) *Function {
        return self.functions.items[ref.id];
    }

    pub fn getFunctionByName(self: *Module, name: []const u8) ?*Function {
        const id = self.function_names.get(name) orelse return null;
        return self.functions.items[id];
    }

    pub fn createFunction(
        self: *Module,
        allocator: std.mem.Allocator,
        name: []const u8,
        params: []const Params,
        ret_type: tt.SemaType,
    ) !*Function {
        const ref: inst.FunctionRef = .{ .id = self.next_function_id };
        self.next_function_id += 1;

        const function = try allocator.create(Function);
        errdefer allocator.destroy(function);
        function.* = .init(ref, name, ret_type);

        for (params) |p| try function.appendParam(allocator, p);

        try self.functions.append(allocator, function);
        try self.function_names.put(allocator, name, ref.id);

        return function;
    }
};
