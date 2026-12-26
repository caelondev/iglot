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
const Object = @import("object.zig").Object;
const IglotValue = @import("values.zig").IglotValue;
const StructDesc = @import("../middle_end/ir/module.zig").StructDesc;

pub const Color = enum { white, gray, black };

pub const ObjectHeap = struct {
    allocator: std.mem.Allocator,

    // slot `n` is vacant (tombstone) when `objects[n] == null`
    objects: std.ArrayList(?*Object),

    // GC color of each slot. `marks.items[i]` corresponds to `objects.items[i]`
    // and both arrays always have the same length
    marks: std.ArrayList(Color),

    // indices of vacant slots. `free.capacity >= objects.items.len` is
    // maintained so `release()` can never fail, even during collection
    free: std.ArrayList(usize),

    // GC accounting. the heap only tracks allocations, Kitsune handles the decisions
    allocated_bytes: usize = 0,
    threshold_bytes: usize = 1024 * 1024,
    gc_wanted: bool = false,

    // refs >= this are born black, refs below it are born white.
    // maxInt = all white (pause), 0 = all black (mark/atomic),
    // sweep_index = current sweep position. kitsune owns this value.
    birth_black_from: usize = std.math.maxInt(usize),

    const Self = @This();

    pub fn init(allocator: std.mem.Allocator) Self {
        return .{
            .allocator = allocator,
            .objects = .empty,
            .marks = .empty,
            .free = .empty,
        };
    }

    pub fn createString(self: *Self, value: []const u8) !usize {
        const bytes = try self.allocator.dupe(u8, value);
        errdefer self.allocator.free(bytes);

        const obj = try self.allocator.create(Object);
        errdefer self.allocator.destroy(obj);

        obj.* = .{ .string = .{ .bytes = bytes } };
        return self.install(obj);
    }

    pub fn createArray(self: *Self, elems: []IglotValue) !usize {
        const e = try self.allocator.dupe(IglotValue, elems);
        errdefer self.allocator.free(e);

        const obj = try self.allocator.create(Object);
        errdefer self.allocator.destroy(obj);

        obj.* = .{ .array = .{
            .len = elems.len,
            .elements = e,
        } };

        return self.install(obj);
    }

    pub fn createDynamicArray(self: *Self, elems: []IglotValue) !usize {
        const e = try self.allocator.dupe(IglotValue, elems);
        errdefer self.allocator.free(e);

        const obj = try self.allocator.create(Object);
        errdefer self.allocator.destroy(obj);

        obj.* = .{ .dynamic_array = .{
            .len = elems.len,
            .elements = e,
        } };

        return self.install(obj);
    }

    pub fn createStructInit(self: *Self, desc: *const StructDesc, fields: []IglotValue) !usize {
        const f = try self.allocator.dupe(IglotValue, fields);
        errdefer self.allocator.free(f);

        const obj = try self.allocator.create(Object);
        errdefer self.allocator.destroy(obj);

        obj.* = .{ .struct_init = .{
            .desc = desc,
            .fields = f,
        } };

        return self.install(obj);
    }

    /// inserts an object into a slot, reusing a vacant one when possible.
    /// never runs the collector directly; only sets `gc_wanted`.
    /// the vm checks that flag at a safepoint, after storing the new ref
    /// in a register.
    fn install(self: *Self, obj: *Object) !usize {
        const ref = self.free.pop() orelse blk: {
            try self.objects.ensureUnusedCapacity(self.allocator, 1);
            try self.marks.ensureUnusedCapacity(self.allocator, 1);
            try self.free.ensureTotalCapacity(self.allocator, self.objects.items.len + 1);

            self.objects.appendAssumeCapacity(null);
            self.marks.appendAssumeCapacity(.white);
            break :blk self.objects.items.len - 1;
        };

        self.objects.items[ref] = obj;
        self.marks.items[ref] = if (ref >= self.birth_black_from) .black else .white;
        self.allocated_bytes += objectBytes(obj);
        if (self.allocated_bytes >= self.threshold_bytes) self.gc_wanted = true;

        return ref;
    }

    /// frees the object at slot `ref` and marks the slot as vacant.
    /// guaranteed to never fail by the `free.capacity` invariant.
    pub fn release(self: *Self, ref: usize) void {
        const obj = self.objects.items[ref].?;
        self.allocated_bytes -= objectBytes(obj);
        self.destroyObject(obj);
        self.objects.items[ref] = null;
        self.marks.items[ref] = .white;
        self.free.appendAssumeCapacity(ref);
    }

    pub fn isOccupied(self: *const Self, ref: usize) bool {
        return ref < self.objects.items.len and self.objects.items[ref] != null;
    }

    pub fn resolveRef(self: *Self, ref: usize) *Object {
        return self.objects.items[ref].?;
    }

    pub fn objectBytes(obj: *const Object) usize {
        return @sizeOf(Object) + switch (obj.*) {
            .string => |s| s.bytes.len,
            .array => |a| a.elements.len * @sizeOf(IglotValue),
            .dynamic_array => |a| a.elements.len * @sizeOf(IglotValue),
            .struct_init => |s| s.fields.len * @sizeOf(IglotValue),
        };
    }

    pub fn destroyObject(self: *Self, obj: *Object) void {
        switch (obj.*) {
            .string => |s| self.allocator.free(s.bytes),
            .array => |a| self.allocator.free(a.elements),
            .dynamic_array => |a| self.allocator.free(a.elements),
            .struct_init => |s| self.allocator.free(s.fields),
        }
        self.allocator.destroy(obj);
    }

    pub fn deinit(self: *Self) void {
        for (self.objects.items) |obj| {
            if (obj) |o| self.destroyObject(o);
        }
        self.objects.deinit(self.allocator);
        self.free.deinit(self.allocator);
        self.marks.deinit(self.allocator);
    }
};
