const std = @import("std");
const ast = @import("../../../frontend/parser/ast.zig");
const escapes = @import("../../../frontend/lexer/escapes.zig");
const typed_ast = @import("../../../frontend/sema/typed_ast.zig");
const inst = @import("../instruction.zig");
const tt = @import("../../../frontend/sema/type_table.zig");
const Function = @import("../function.zig").Function;
const IglotIR = @import("../ir.zig").IglotIR;

pub fn buildIntegerLit(ir: *IglotIR, allocator: std.mem.Allocator, i: *const ast.IntegerExpression, sema_type: tt.SemaType) !?inst.VReg {
    const c: struct { inst.ConstantValue, inst.Opcode } = switch (sema_type) {
        .int => .{ .{ .int = @intCast(i.value) }, .const_int },
        .wideint => .{ .{ .wideint = i.value }, .const_wideint },
        else => unreachable,
    };

    const dest = ir.current_fn.newVReg();
    try ir.emit(allocator, .{
        .data = .{ .constant = c[0] },
        .op = c[1],
        .operands = &.{},
        .result = dest,
        .sema_type = sema_type,
    });

    return dest;
}

pub fn buildWideIntegerLit(ir: *IglotIR, allocator: std.mem.Allocator, i: *const ast.WideIntegerExpression, sema_type: tt.SemaType) !?inst.VReg {
    const dest = ir.current_fn.newVReg();
    try ir.emit(allocator, .{
        .data = .{ .constant = .{ .wideint = i.value } },
        .op = .const_wideint,
        .operands = &.{},
        .result = dest,
        .sema_type = sema_type,
    });

    return dest;
}

pub fn buildFloatLit(ir: *IglotIR, allocator: std.mem.Allocator, f: *const ast.FloatExpression, sema_type: tt.SemaType) !?inst.VReg {
    const c: struct { inst.ConstantValue, inst.Opcode } = switch (sema_type) {
        .float => .{ .{ .float = @floatCast(f.value) }, .const_float },
        .double => .{ .{ .double = f.value }, .const_double },
        else => unreachable,
    };

    const dest = ir.current_fn.newVReg();
    try ir.emit(allocator, .{
        .data = .{ .constant = c[0] },
        .op = c[1],
        .operands = &.{},
        .result = dest,
        .sema_type = sema_type,
    });

    return dest;
}

pub fn buildDoubleLit(ir: *IglotIR, allocator: std.mem.Allocator, i: *const typed_ast.TypedDoubleExpr, sema_type: tt.SemaType) !?inst.VReg {
    const dest = ir.current_fn.newVReg();
    try ir.emit(allocator, .{
        .data = .{ .constant = .{ .double = @as(f64, i.value) } },
        .op = .const_double,
        .operands = &.{},
        .result = dest,
        .sema_type = sema_type,
    });

    return dest;
}

pub fn buildStringLit(ir: *IglotIR, allocator: std.mem.Allocator, s: *const ast.StringExpression, sema_type: tt.SemaType) !?inst.VReg {
    const dest = ir.current_fn.newVReg();
    const value = try escapes.decodeString(allocator, s.value);
    try ir.emit(allocator, .{
        .data = .{ .constant = .{ .string = value } },
        .op = .const_string,
        .operands = &.{},
        .result = dest,
        .sema_type = sema_type,
    });

    return dest;
}
pub fn buildCharLit(ir: *IglotIR, allocator: std.mem.Allocator, s: *const ast.CharExpression, sema_type: tt.SemaType) !?inst.VReg {
    const dest = ir.current_fn.newVReg();
    const value = try escapes.decodeChar(s.value);

    try ir.emit(allocator, .{
        .data = .{ .constant = .{ .char = value } },
        .op = .const_char,
        .operands = &.{},
        .result = dest,
        .sema_type = sema_type,
    });

    return dest;
}
