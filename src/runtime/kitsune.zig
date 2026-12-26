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
const ObjectHeap = @import("object_heap.zig").ObjectHeap;
const IglotVM = @import("vm.zig").IglotVM;

const KitsunePhase = enum { pause, mark, atomic, sweep };

/// OutOfMemory comes from the gray list. DanglingRef means a root or a field
/// pointed at a vacant slot, which is always a vm/gc bug (missed root, stale
/// register). treat it as an internal error, never a user-facing one.
pub const KitsuneError = std.mem.Allocator.Error || error{DanglingRef};

pub const Kitsune = struct {
    allocator: std.mem.Allocator,

    // both are set by bind(), the vm doesn't have a stable address before that
    vm: *IglotVM,
    heap: *ObjectHeap,

    phase: KitsunePhase = .pause,
    gray: std.ArrayList(usize) = .empty,
    sweep_idx: usize = 0,

    // set when a write barrier couldn't push to the gray list (OOM).
    // the atomic phase fixes it by retracing every black object.
    gray_overflow: bool = false,

    min_threshold_bytes: usize = 1024 * 1024,
    growth_factor: usize = 2,
    cycles: usize = 0,

    // work units per poll. counts refs examined during marking and slots
    // visited during sweeping
    step_budget: usize = 256,

    // heap growth limit during a cycle, relative to the heap size at its
    // start. exceeding this forces the cycle to finish immediately.
    // 0 disables the limit (used for stress tests).
    emergency_factor: usize = 2,

    const Self = @This();

    pub fn init(allocator: std.mem.Allocator) Self {
        return .{
            .allocator = allocator,
            .vm = undefined,
            .heap = undefined,
        };
    }

    pub fn bind(self: *Self, vm: *IglotVM) void {
        self.vm = vm;
        self.heap = &vm.object_heap;
    }

    pub fn deinit(self: *Self) void {
        self.gray.deinit(self.allocator);
    }

    /// called by the vm at a safepoint, right after storing a fresh ref
    /// in a register. stop-the-world for now.
    pub fn poll(self: *Self) KitsuneError!void {
        if (self.phase == .pause and !self.heap.gc_wanted) return;

        if (self.emergency_factor != 0 and
            self.heap.allocated_bytes >= self.heap.threshold_bytes *| self.emergency_factor)
        {
            return self.collect();
        }

        _ = try self.step(self.step_budget);
    }

    pub fn collect(self: *Self) KitsuneError!void {
        while (!try self.step(std.math.maxInt(usize))) {}
    }

    /// does up to `budget` units of work (refs examined during marking,
    /// slots visited during sweeping). returns true when a cycle finishes.
    /// starts a new cycle when called while paused.
    pub fn step(self: *Self, budget: usize) KitsuneError!bool {
        var left = budget;
        while (true) {
            switch (self.phase) {
                .pause => try self.startCycle(),
                .mark => {
                    if (try self.drain(&left)) self.phase = .atomic else return false;
                },
                .atomic => {
                    try self.atomicPhase();
                    self.beginSweep();
                },
                .sweep => {
                    if (self.sweepSome(&left)) {
                        self.finishCycle();
                        return true;
                    }
                    return false;
                },
            }
        }
    }

    fn markValue(self: *Self, v: IglotValue) KitsuneError!void {
        switch (v) {
            .heap_ref => |ref| try self.markRef(ref),
            else => {},
        }
    }

    fn markRef(self: *Self, ref: usize) KitsuneError!void {
        if (!self.heap.isOccupied(ref)) return error.DanglingRef;
        if (self.heap.marks.items[ref] != .white) return;
        try self.gray.append(self.allocator, ref);
        self.heap.marks.items[ref] = .gray;
    }

    /// backward write barrier for heap references. runs after storing a ref
    /// into a heap object (array set, struct set, dynamic array push) and
    /// after creating an array, dynamic array, or struct. black parents are
    /// moved back to gray for retracing. register writes need no barrier
    /// since registers are rescanned during the atomic phase. no-op outside
    /// the mark phase.
    pub fn barrierBack(self: *Self, ref: usize) void {
        if (self.phase != .mark) return;
        if (self.heap.marks.items[ref] != .black) return;
        self.gray.append(self.allocator, ref) catch {
            self.gray_overflow = true;
            return;
        };

        self.heap.marks.items[ref] = .gray;
    }

    /// all registers in `regs.items` are live. a callee window can end below
    /// the caller's frame end, but the caller's upper registers are still live,
    /// so the entire list must be scanned.
    fn scanRoots(self: *Self) KitsuneError!void {
        for (self.vm.regs.items) |v| try self.markValue(v);
        for (self.vm.globals.items) |v| try self.markValue(v);
    }

    pub fn startCycle(self: *Self) KitsuneError!void {
        try self.gray.ensureTotalCapacity(self.allocator, self.heap.objects.items.len);
        self.gray_overflow = false;
        self.phase = .mark;

        // everything allocated from now until sweep reaches it is born black
        self.heap.birth_black_from = 0;
        try self.scanRoots();
    }

    /// pops gray objects, marks them black, and traces their references.
    /// returns true when the gray list is empty, false when the budget runs out.
    fn drain(self: *Self, left: *usize) KitsuneError!bool {
        while (self.gray.items.len > 0) {
            if (left.* == 0) return false;
            const ref = self.gray.pop().?;
            const obj = self.heap.objects.items[ref] orelse return error.DanglingRef;
            self.heap.marks.items[ref] = .black;
            const work = try self.trace(obj);
            left.* -|= work;
        }

        return true;
    }

    /// stops execution, rescans roots, and finishes marking.
    /// retraces black objects if the gray list overflowed.
    fn atomicPhase(self: *Self) KitsuneError!void {
        var unlimited: usize = std.math.maxInt(usize);
        try self.scanRoots();
        _ = try self.drain(&unlimited);

        if (self.gray_overflow) {
            self.gray_overflow = false;
            for (self.heap.objects.items, 0..) |slot, i| {
                const obj = slot orelse continue;
                if (self.heap.marks.items[i] == .black) _ = try self.trace(obj);
            }

            _ = try self.drain(&unlimited);
        }

        if (std.debug.runtime_safety) self.verifyNoBlackToWhite();
    }

    fn beginSweep(self: *Self) void {
        self.phase = .sweep;
        self.sweep_idx = 0;

        // no objects have been swept yet, so new allocations are black
        // and survive the current sweep
        self.heap.birth_black_from = 0;
    }

    /// returns true when the end of the heap has been reached.
    fn sweepSome(self: *Self, left: *usize) bool {
        while (self.sweep_idx < self.heap.objects.items.len) {
            if (left.* == 0) return false;
            const i = self.sweep_idx;
            self.sweep_idx += 1;

            // allocations on the swept side are born white for the next cycle;
            // allocations on the unswept side are born black
            self.heap.birth_black_from = self.sweep_idx;
            left.* -= 1;

            if (self.heap.objects.items[i] == null) continue;
            if (self.heap.marks.items[i] == .white) {
                self.heap.release(i);
            } else {
                self.heap.marks.items[i] = .white;
            }
        }

        return true;
    }

    fn finishCycle(self: *Self) void {
        self.phase = .pause;
        self.sweep_idx = 0;
        self.heap.birth_black_from = std.math.maxInt(usize);
        self.gray.clearRetainingCapacity();
        self.cycles += 1;

        const survivors = self.heap.allocated_bytes;
        self.heap.threshold_bytes = @max(self.min_threshold_bytes, survivors *| self.growth_factor);
        self.heap.gc_wanted = false;
    }

    fn children(obj: *const Object) []const IglotValue {
        return switch (obj.*) {
            .string => &.{},
            .array => |a| a.elements[0..a.len],
            .dynamic_array => |a| a.elements[0..a.len],
            .struct_init => |s| s.fields,
        };
    }

    fn trace(self: *Self, obj: *const Object) KitsuneError!usize {
        const vals = children(obj);
        for (vals) |v| try self.markValue(v);
        return vals.len + 1;
    }

    /// debug only: after marking finishes no black object may point at a white one.
    /// a failure here means a missing barrierBack somewhere.
    fn verifyNoBlackToWhite(self: *Self) void {
        for (self.heap.objects.items, 0..) |slot, i| {
            const obj = slot orelse continue;
            if (self.heap.marks.items[i] != .black) continue;
            for (children(obj)) |v| {
                if (v == .heap_ref) std.debug.assert(self.heap.marks.items[v.heap_ref] != .white);
            }
        }
    }
};
