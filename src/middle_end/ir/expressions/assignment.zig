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
const typed_ast = @import("../../../frontend/sema/typed_ast.zig");
const TokenKind = @import("../../../frontend/lexer/tokens.zig").TokenKind;
const inst = @import("../instruction.zig");
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildAssignmentExpr(ir: *IglotIR, allocator: std.mem.Allocator, a: *const typed_ast.TypedAssignment) !?inst.VReg {
    switch (a.assignee.kind) {
        .index => |i| {
            const dest = try ir.buildExpression(allocator, i.left) orelse return null;
            const index_ref = try ir.buildExpression(allocator, i.index) orelse return null;
            const rhs = try ir.buildExpression(allocator, a.value) orelse return null;

            switch (i.left.sem_type) {
                .string => {
                    try ir.emit(allocator, .{
                        .op = .string_set,
                        .sema_type = i.sema_type,
                        .operands = try allocator.dupe(inst.VReg, &.{ dest, rhs }),
                        .data = .{ .index = index_ref },
                        .result = null,
                    });
                },
                .array => switch (i.left.sem_type.array.size) {
                    .dynamic => {
                        try ir.emit(allocator, .{
                            .op = .dyn_array_set,
                            .sema_type = i.sema_type,
                            .operands = try allocator.dupe(inst.VReg, &.{ dest, rhs }),
                            .data = .{ .index = index_ref },
                            .result = null,
                        });
                    },
                    .infer, .known, .unbounded, .unknown => {
                        try ir.emit(allocator, .{
                            .op = .array_set,
                            .sema_type = i.sema_type,
                            .operands = try allocator.dupe(inst.VReg, &.{ dest, rhs }),
                            .data = .{ .index = index_ref },
                            .result = null,
                        });
                    },
                },
                else => unreachable,
            }

            return rhs;
        },
        .identifier => |*i| {
            const rhs = try ir.buildExpression(allocator, a.value) orelse return null;

            if (ir.current_scope.resolve(i.value)) |reg| {
                try ir.emit(allocator, .{
                    .op = .mov,
                    .sema_type = a.assignee.sem_type,
                    .data = .none,
                    .operands = try allocator.dupe(inst.VReg, &.{rhs}),
                    .result = reg,
                });
                return rhs;
            }

            const symbol = if (ir.global_symtab.contains(i.value))
                i.value
            else
                try ir.symbolName(allocator, ir.current_module, i.value);
            const ref = ir.global_symtab.get(symbol) orelse unreachable; // sema rejects assigning to non-variables

            try ir.emit(allocator, .{
                .op = .store_global,
                .sema_type = a.assignee.sem_type,
                .data = .{ .global = ref },
                .operands = try allocator.dupe(inst.VReg, &.{rhs}),
                .result = null,
            });

            return rhs;
        },
        .member => |*m| {
            const obj = try ir.buildExpression(allocator, m.object) orelse return null;
            const rhs = try ir.buildExpression(allocator, a.value) orelse return null;

            // object's sem_type is guaranteed to be a struct by sema
            const struct_type = m.object.sem_type.@"struct";
            const field_idx: u32 = @intCast(struct_type.name_index_map.get(m.property.value).?);

            try ir.emit(allocator, .{
                .op = .struct_set,
                .sema_type = a.assignee.sem_type,
                .operands = try allocator.dupe(inst.VReg, &.{ obj, rhs }),
                .data = .{ .field_index = field_idx },
                .result = null,
            });

            return rhs;
        },

        else => unreachable,
    }
}
