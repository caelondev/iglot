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
const bc = @import("bytecode.zig");
const SemaType = @import("../frontend/sema/type_table.zig").SemaType;
const Span = @import("../frontend/lexer/tokens.zig").Span;
const StructDesc = @import("../middle_end/ir/module.zig").StructDesc;
const SourceFile = @import("../middle_end/ir/module.zig").SourceFile;

pub const Function = struct {
    name: []const u8,
    code_start: u32 = 0,
    param_count: u16,
    reg_count: u16 = 0,
    code: std.ArrayList(bc.Instruction),
    ret_type: SemaType,
    locs: std.ArrayList(Location) = .empty,

    pub fn init(name: []const u8, param_count: u16, ret_type: SemaType) Function {
        return .{
            .name = name,
            .param_count = param_count,
            .reg_count = 0,
            .code = .empty,
            .ret_type = ret_type,
        };
    }

    pub fn deinit(self: *Function, allocator: std.mem.Allocator) void {
        self.code.deinit(allocator);
        self.locs.deinit(allocator);
    }
};

pub const ConstantPool = struct {
    ints: std.ArrayListUnmanaged(i64),
    wideints: std.ArrayListUnmanaged(i128),
    floats: std.ArrayListUnmanaged(f32),
    doubles: std.ArrayListUnmanaged(f64),
    strings: std.ArrayListUnmanaged([]const u8),
    chars: std.ArrayListUnmanaged(u21),

    pub fn init() ConstantPool {
        return .{
            .ints = .empty,
            .wideints = .empty,
            .floats = .empty,
            .doubles = .empty,
            .strings = .empty,
            .chars = .empty,
        };
    }

    pub fn deinit(self: *ConstantPool, alloc: std.mem.Allocator) void {
        self.ints.deinit(alloc);
        self.wideints.deinit(alloc);
        self.floats.deinit(alloc);
        self.doubles.deinit(alloc);
        self.strings.deinit(alloc);
        self.chars.deinit(alloc);
    }

    pub fn addInt(self: *ConstantPool, alloc: std.mem.Allocator, v: i64) !u32 {
        return intern(i64, &self.ints, alloc, v);
    }

    pub fn addWideInt(self: *ConstantPool, alloc: std.mem.Allocator, v: i128) !u32 {
        return intern(i128, &self.wideints, alloc, v);
    }
    pub fn addFloat(self: *ConstantPool, alloc: std.mem.Allocator, v: f32) !u32 {
        return intern(f32, &self.floats, alloc, v);
    }
    pub fn addDouble(self: *ConstantPool, alloc: std.mem.Allocator, v: f64) !u32 {
        return intern(f64, &self.doubles, alloc, v);
    }
    pub fn addChar(self: *ConstantPool, alloc: std.mem.Allocator, v: u21) !u32 {
        return intern(u21, &self.chars, alloc, v);
    }
    pub fn addString(self: *ConstantPool, alloc: std.mem.Allocator, s: []const u8) !u32 {
        for (self.strings.items, 0..) |interned, i| {
            if (std.mem.eql(u8, interned, s)) return @intCast(i);
        }

        const owned = try alloc.dupe(u8, s);
        errdefer alloc.free(owned);
        try self.strings.append(alloc, owned);
        return @intCast(self.strings.items.len - 1);
    }

    fn intern(T: type, list: *std.ArrayList(T), allocator: std.mem.Allocator, v: T) !u32 {
        for (list.items, 0..) |existing, i| {
            if (std.mem.eql(u8, std.mem.asBytes(&existing), std.mem.asBytes(&v))) {
                return @intCast(i);
            }
        }
        try list.append(allocator, v);
        return @intCast(list.items.len - 1);
    }
};

pub const Location = struct {
    file: u32,
    span: Span,
};

pub const Module = struct {
    functions: std.ArrayList(Function),
    struct_descs: std.ArrayList(StructDesc),
    constants: ConstantPool,
    global_count: u32,
    entry: ?u32,
    init_fn: ?u32,
    cur_loc: Location = .{ .file = 0, .span = std.mem.zeroes(Span) },
    files: std.ArrayList(SourceFile),

    const Self = @This();
    pub fn init() Self {
        return .{
            .functions = .empty,
            .constants = .init(),
            .global_count = 0,
            .entry = null,
            .init_fn = null,
            .struct_descs = .empty,
            .files = .empty,
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.functions.deinit(allocator);
        self.constants.deinit(allocator);
        self.struct_descs.deinit(allocator);
    }

    pub fn declareFunction(self: *Self, allocator: std.mem.Allocator, name: []const u8, param_count: u16, ret_type: SemaType) !u32 {
        try self.functions.append(allocator, .init(name, param_count, ret_type));
        return @intCast(self.functions.items.len - 1);
    }

    pub fn emit(self: *Self, allocator: std.mem.Allocator, func_ref: u32, inst: bc.Instruction) !u32 {
        const code = &self.functions.items[func_ref].code;
        const locs = &self.functions.items[func_ref].locs;

        try code.append(allocator, inst);
        try locs.append(allocator, self.cur_loc);
        return @intCast(code.items.len - 1);
    }

    pub fn fileById(self: *const Self, id: u32) ?*const SourceFile {
        for (self.files.items) |*f| if (f.id == id) return f;
        return null;
    }
};
