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
const inst = @import("instruction.zig");
const typed_ast = @import("../../frontend/sema/typed_ast.zig");
const ast = @import("../../frontend/parser/ast.zig");
const tt = @import("../../frontend/sema/type_table.zig");
const builtins = @import("../../runtime/builtins.zig");
const generics = @import("../../frontend/sema/generics.zig");
const Span = @import("../../frontend/lexer/tokens.zig").Span;
const IglotModule = @import("../../driver/module.zig").IglotModule;
const Module = @import("module.zig").Module;
const SourceFile = @import("module.zig").SourceFile;
const Function = @import("function.zig").Function;
const Params = @import("function.zig").Params;
const BasicBlock = @import("basic_block.zig").BasicBlock;
const ScopeStack = @import("scope_table.zig").ScopeStack;
const OrderedGlobals = @import("../../frontend/sema/sema.zig").OrderedGlobal;

const cfg = @import("../passes/simplify_cfg.zig");
const constant_folding = @import("../passes/constant_folding.zig");
const dead_code_elimination = @import("../passes/dead_code_elimination.zig");

const buildFunctionDecl = @import("statements/function_decl.zig").buildFunctionDecl;
const buildVariableDecl = @import("statements/variable_decl.zig").buildVariableDecl;
const buildLoopStmt = @import("statements/loop.zig").buildLoopStmt;
const buildIfStmt = @import("statements/if_stmt.zig").buildIfStmt;
const buildWhileStmt = @import("statements/while.zig").buildWhileStmt;
const buildForStmt = @import("statements/for.zig").buildForStmt;

const lit = @import("expressions/literal.zig");
const buildUnaryExpr = @import("expressions/unary.zig").buildUnaryExpr;
const buildBinaryExpr = @import("expressions/binary.zig").buildBinaryExpr;
const buildAssignmentExpr = @import("expressions/assignment.zig").buildAssignmentExpr;
const buildArrayExpr = @import("expressions/array.zig").buildArrayExpr;
const buildCallExpr = @import("expressions/call.zig").buildCallExpr;
const buildIndexExpr = @import("expressions/index.zig").buildIndexExpr;
const buildStructInitExpr = @import("expressions/struct_init.zig").buildStructInitExpr;
const buildMemberExpr = @import("expressions/member.zig").buildMemberExpr;
const buildNullUnwrapExpr = @import("expressions/null_unwrap.zig").buildNullUnwrapExpr;
const buildBreakExpr = @import("expressions/break.zig").buildBreakExpr;
const buildContinueExpr = @import("expressions/continue.zig").buildContinueExpr;
const buildReturnExpr = @import("expressions/return.zig").buildReturnExpr;
const buildBlockExpr = @import("expressions/block.zig").buildBlockExpr;
const buildPropExpr = @import("expressions/prop.zig").buildPropExpr;

const passes = .{
    cfg.foldRedundantCondBranches,
    cfg.threadJumps,
    cfg.dropUnreachable,
    cfg.mergeChains,
    constant_folding.run,
    dead_code_elimination.run,
};

const IdentKind = @import("expressions/call.zig").IdentKind;
const ResolvedIdent = @import("expressions/call.zig").ResolvedIdent;
const LoopContext = struct {
    continue_block: inst.BlockRef,
    break_block: inst.BlockRef,
};

pub const BlockExpressionContext = struct {
    name: []const u8,
    yield_dest: inst.VReg,
    end_block: *BasicBlock,
};

pub const IglotIR = struct {
    module: Module,

    current_fn: *Function,
    current_block: *BasicBlock,
    current_scope: *ScopeStack,
    cur_span: Span,

    loop_stack: std.ArrayList(LoopContext),
    block_expr_stack: std.ArrayList(BlockExpressionContext),

    global_symtab: std.StringHashMapUnmanaged(inst.GlobalRef),
    struct_ids: std.StringHashMapUnmanaged(u32),
    current_module: u32,
    entry_module: u32,

    const Self = @This();
    pub fn init() Self {
        return .{
            .module = .init(),

            .current_scope = undefined,
            .current_fn = undefined,
            .current_block = undefined,
            .cur_span = .empty(),

            .loop_stack = .empty,
            .block_expr_stack = .empty,

            .global_symtab = .empty,
            .struct_ids = .empty,
            .current_module = 0,
            .entry_module = 0,
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.global_symtab.deinit(allocator);
        self.loop_stack.deinit(allocator);
        self.current_scope.deinit(allocator);
    }

    pub fn buildModules(
        self: *Self,
        allocator: std.mem.Allocator,
        programs: []typed_ast.TypedProgram,
        globals: []const OrderedGlobals,
        instances: []const generics.InstancedFunction,
        files: []const SourceFile,
    ) !?*Module {
        // the entry module is always last
        const entry = programs[programs.len - 1].module_id;
        self.entry_module = entry;
        try self.module.files.appendSlice(allocator, files);

        const init_fn = try self.module.createFunction(allocator, "@$__global_init", &.{}, .void);
        const entry_bb = try init_fn.newBlock(allocator, "entry");

        self.current_fn = init_fn;
        self.goToBlock(entry_bb);
        try self.initIglotBuiltins(allocator);

        // declare all functions and globals
        for (programs) |prog| {
            self.current_module = prog.module_id;
            for (prog.body) |stmt| try self.hoistDeclaration(allocator, stmt);
        }
        for (globals) |g| {
            self.current_module = g.module_id;
            try self.hoistDeclaration(allocator, g.stmt.*);
        }
        for (instances) |i| {
            self.current_module = i.module_id;
            try self.hoistFunction(allocator, &i.func);
        }

        // initialize globals in dependency order
        var init_bb = entry_bb;
        for (globals) |g| {
            self.current_module = g.module_id;
            const scope_stack = try allocator.create(ScopeStack);
            scope_stack.* = .init();
            self.current_scope = scope_stack;
            self.current_fn = init_fn;
            self.goToBlock(init_bb);
            try self.buildTopLevelStmt(allocator, g.stmt.*) orelse return null;
            init_bb = self.current_block; // an initializer may create new blocks
        }

        // build functions
        for (programs) |prog| {
            self.current_module = prog.module_id;
            const scope_stack = try allocator.create(ScopeStack);
            scope_stack.* = .init();
            self.current_scope = scope_stack;
            for (prog.body) |stmt| {
                try self.buildTopLevelStmt(allocator, stmt) orelse return null;
            }
        }

        for (instances) |i| {
            self.current_module = i.module_id;
            const scope_stack = try allocator.create(ScopeStack);
            scope_stack.* = .init();
            self.current_scope = scope_stack;
            try buildFunctionDecl(self, allocator, &i.func) orelse return null;
        }

        self.current_fn = init_fn;
        self.goToBlock(init_bb);

        // terminate @$__global_init only after all top-level stmts
        // (including global var initializers) have been emitted
        try self.emit(allocator, .{
            .op = .ret_void,
            .operands = &.{},
            .result = null,
            .data = .none,
            .sema_type = .void,
        });

        try self.optimize(allocator);

        const module = try allocator.create(Module);
        module.* = self.module;

        return module;
    }

    pub fn optimize(self: *Self, allocator: std.mem.Allocator) !void {
        for (self.module.functions.items) |f| {
            var did_change = true;
            while (did_change) {
                did_change = false;
                inline for (passes) |pass| try pass(allocator, f, &did_change);
            }
        }
    }

    fn hoistDeclaration(self: *Self, allocator: std.mem.Allocator, stmt: typed_ast.TypedStmt) !void {
        switch (stmt) {
            .function_decl => |*f| try self.hoistFunction(allocator, f),
            .variable_declaration => |*v| {
                const name = try self.symbolName(allocator, self.current_module, v.identifier.value);
                _ = try self.addGlobal(allocator, name, v.sema_type);
            },
            else => {},
        }
    }

    fn hoistFunction(
        self: *Self,
        allocator: std.mem.Allocator,
        f: *const typed_ast.TypedFunctionDeclarationStatement,
    ) !void {
        var params: std.ArrayList(Params) = .empty;

        for (f.parameters, 0..) |p, i| {
            try params.append(allocator, .{
                .name = p.identifier.value,
                .sema_type = p.param_type,
                .index = @intCast(i),
            });
        }

        _ = try self.module.createFunction(
            allocator,
            try self.symbolName(allocator, self.current_module, f.identifier.value),
            try params.toOwnedSlice(allocator),
            f.return_type,
        );
    }

    pub fn initIglotBuiltins(self: *Self, allocator: std.mem.Allocator) !void {
        try self.buildBuiltinGlobal(allocator, "true", .bool, .{ .op = .const_bool, .const_data = .{ .bool = true } });
        try self.buildBuiltinGlobal(allocator, "false", .bool, .{ .op = .const_bool, .const_data = .{ .bool = false } });
        try self.buildBuiltinGlobal(allocator, "null", .null, .{ .op = .const_bool, .const_data = .null });
    }

    fn buildBuiltinGlobal(self: *Self, allocator: std.mem.Allocator, global_name: []const u8, sema_type: tt.SemaType, lit_instr: struct { op: inst.Opcode, const_data: inst.ConstantValue }) !void {
        const ref = try self.addGlobal(allocator, global_name, sema_type);
        const dest = self.current_fn.newVReg();
        try self.emit(allocator, .{
            .op = lit_instr.op,
            .data = .{ .constant = lit_instr.const_data },
            .operands = &.{},
            .sema_type = sema_type,
            .result = dest,
        });
        try self.emit(allocator, .{
            .op = .store_global,
            .data = .{ .global = ref },
            .operands = try allocator.dupe(inst.VReg, &.{dest}),
            .sema_type = sema_type,
            .result = null,
        });
    }

    pub fn buildTopLevelStmt(self: *Self, allocator: std.mem.Allocator, stmt: typed_ast.TypedStmt) !?void {
        switch (stmt) {
            .function_decl => |*f| try buildFunctionDecl(self, allocator, f) orelse return null,
            .struct_decl => {},
            .variable_declaration => |*v| {
                const name = try self.symbolName(allocator, self.current_module, v.identifier.value);

                // already registered by hoistDeclaration
                const ref = self.global_symtab.get(name) orelse unreachable;

                const value_reg = try self.buildExpression(allocator, &v.value.*) orelse unreachable;
                try self.emit(allocator, .{
                    .op = .store_global,
                    .data = .{ .global = ref },
                    .operands = try allocator.dupe(inst.VReg, &.{value_reg}),
                    .sema_type = v.sema_type,
                    .result = null,
                });
            },

            else => |s| {
                const msg = try std.fmt.allocPrint(allocator, "illegal top level stmt {s}", .{@tagName(s)});
                @panic(msg);
            },
        }
    }

    pub fn buildStmt(self: *Self, allocator: std.mem.Allocator, stmt: typed_ast.TypedStmt) anyerror!void {
        switch (stmt) {
            .expression => |*e| _ = try self.buildExpression(allocator, e.typed),
            .variable_declaration => |*v| try buildVariableDecl(self, allocator, v),
            .loop => |*l| try buildLoopStmt(self, allocator, l),
            .while_stmt => |*w| try buildWhileStmt(self, allocator, w),
            .if_stmt => |*i| try buildIfStmt(self, allocator, i),

            .scoped => |s| try self.buildScopedStmt(allocator, s),
            .block => |b| try self.buildBodyStmt(allocator, b),

            .struct_decl => {},
            .for_stmt => |*f| try buildForStmt(self, allocator, f),
            .function_decl => unreachable,
        }
    }

    pub fn buildExpression(self: *Self, allocator: std.mem.Allocator, expr: *const typed_ast.TypedExpr) anyerror!?inst.VReg {
        const saved_span = self.cur_span;
        self.cur_span = expr.span;
        defer self.cur_span = saved_span;

        const sema_type = expr.sem_type;

        return switch (expr.kind) {
            .integer => |*i| try lit.buildIntegerLit(self, allocator, i, sema_type),
            .wide_integer => |*i| try lit.buildWideIntegerLit(self, allocator, i, sema_type),
            .float => |*f| try lit.buildFloatLit(self, allocator, f, sema_type),
            .double => |*d| try lit.buildDoubleLit(self, allocator, d, sema_type),
            .string => |*s| try lit.buildStringLit(self, allocator, s, sema_type),
            .char => |*c| try lit.buildCharLit(self, allocator, c, sema_type),
            .assignment => |*a| try buildAssignmentExpr(self, allocator, a),
            .identifier => |*i| (try self.resolveIdentifier(allocator, i, sema_type)).reg,

            .unary => |*u| try buildUnaryExpr(self, allocator, u),
            .binary => |*b| try buildBinaryExpr(self, allocator, b),

            .call => |*c| try buildCallExpr(self, allocator, c),
            .array => |*a| try buildArrayExpr(self, allocator, a),
            .index => |*i| try buildIndexExpr(self, allocator, i),

            .struct_init => |*s| try buildStructInitExpr(self, allocator, s, sema_type),
            .member => |*m| try buildMemberExpr(self, allocator, m),
            .builtin_member => |*m| blk: {
                const dest = self.current_fn.newVReg();
                const obj_dest = try self.buildExpression(allocator, m.object) orelse return null;

                switch (m.member) {
                    .count => {
                        const it: typed_ast.IterableKind = switch (m.object.sem_type) {
                            .string => .string,
                            .array => .array,
                            else => unreachable,
                        };

                        try self.emitObjLen(allocator, .{ .value = m.object, .kind = it }, obj_dest, dest);
                    },
                }

                break :blk dest;
            },
            .null_unwrap => |*n| try buildNullUnwrapExpr(self, allocator, n),
            .module_ref => |*mr| (try self.resolveModuleRef(allocator, mr, sema_type)).reg,
            .break_expr => |*b| try buildBreakExpr(self, allocator, b) orelse return null,
            .return_expr => |*r| try buildReturnExpr(self, allocator, r),
            .continue_expr => |*c| try buildContinueExpr(self, allocator, c),
            .block_expr => |*b| try buildBlockExpr(self, allocator, b),
            .prop_expr => |*p| try buildPropExpr(self, allocator, p),
        };
    }

    pub fn emitObjLen(
        self: *Self,
        allocator: std.mem.Allocator,
        coll: typed_ast.TypedCollection,
        obj_dest: ?inst.VReg,
        dest: inst.VReg,
    ) !void {
        switch (coll.kind) {
            .array => {
                switch (coll.value.sem_type.array.size) {
                    .known => |size| {
                        try self.emit(allocator, .{
                            .data = .{ .constant = .{ .int = @intCast(size) } },
                            .op = .const_int,
                            .operands = &.{},
                            .result = dest,
                            .sema_type = .int,
                        });
                    },
                    .dynamic => {
                        try self.emit(allocator, .{
                            .data = .none,
                            .op = .dyn_array_len,
                            .operands = try allocator.dupe(inst.VReg, &.{obj_dest.?}),
                            .result = dest,
                            .sema_type = .int,
                        });
                    },

                    // sema guarantees resolve array size
                    .infer, .unbounded, .unknown => unreachable,
                }
            },
            .string => {
                try self.emit(allocator, .{
                    .data = .none,
                    .op = .string_len,
                    .operands = try allocator.dupe(inst.VReg, &.{obj_dest.?}),
                    .result = dest,
                    .sema_type = .int,
                });
            },
        }
    }

    pub fn buildBodyStmt(self: *Self, allocator: std.mem.Allocator, block: typed_ast.TypedBlockStatement) !void {
        for (block.typed_stmts) |stmt| {
            try self.buildStmt(allocator, stmt);
        }
    }
    pub fn buildScopedStmt(self: *Self, allocator: std.mem.Allocator, block: typed_ast.TypedScopedStatement) !void {
        for (block.typed_stmts) |stmt| {
            try self.buildStmt(allocator, stmt);
        }
    }

    pub fn resolveIdentifier(self: *Self, allocator: std.mem.Allocator, i: *const typed_ast.TypedIdentifier, sema_type: tt.SemaType) !ResolvedIdent {
        if (self.current_scope.resolve(i.value)) |reg| {
            return .{ .reg = reg, .kind = .local };
        }

        if (self.global_symtab.contains(i.value)) {
            return self.loadSymbol(allocator, i.value, sema_type);
        }

        const symbol = try self.symbolName(allocator, self.current_module, i.value);
        return self.loadSymbol(allocator, symbol, sema_type);
    }

    fn resolveModuleRef(self: *Self, allocator: std.mem.Allocator, ref: *const typed_ast.TypedModuleRef, sema_type: tt.SemaType) !ResolvedIdent {
        const symbol = try self.symbolName(allocator, ref.module_id, ref.name);
        return try self.loadSymbol(allocator, symbol, sema_type);
    }

    pub fn loadSymbol(self: *Self, allocator: std.mem.Allocator, symbol: []const u8, sema_type: tt.SemaType) !ResolvedIdent {
        if (self.global_symtab.get(symbol)) |ref| {
            const dest = self.current_fn.newVReg();
            try self.emit(allocator, .{
                .data = .{ .global = ref },
                .op = .load_global,
                .operands = &.{},
                .sema_type = sema_type,
                .result = dest,
            });
            return .{ .reg = dest, .kind = .global };
        }

        const func = self.module.getFunctionByName(symbol) orelse unreachable;
        const dest = self.current_fn.newVReg();
        try self.emit(allocator, .{
            .data = .{ .constant = .{ .func = func.function_ref } },
            .op = .load_fn,
            .operands = &.{},
            .sema_type = sema_type,
            .result = dest,
        });
        return .{ .reg = dest, .kind = .func };
    }

    pub fn emit(self: *Self, allocator: std.mem.Allocator, instruction: inst.Instruction) !void {
        var i = instruction;
        if (i.span.line_start == 0) i.span = self.cur_span;
        i.file = self.current_module;
        try self.current_block.instructions.append(allocator, i);
    }

    pub const Branch = union(enum) {
        cond_branch: struct {
            condition: inst.VReg,
            true_block: inst.BlockRef,
            false_block: inst.BlockRef,
        },
        target: inst.BlockRef,
    };

    pub fn emitBranch(self: *Self, allocator: std.mem.Allocator, branch: Branch) !void {
        const op: inst.Opcode = if (branch == .target) .br else .cond_br;
        const data: inst.Instruction.Data =
            if (branch == .target) .{ .branch_target = branch.target } else .{
                .cond_branch = .{
                    .true_block = branch.cond_branch.true_block,
                    .false_block = branch.cond_branch.false_block,
                },
            };

        switch (data) {
            .cond_branch => {
                try self.emit(allocator, .{
                    .data = data,
                    .op = op,
                    .operands = try allocator.dupe(inst.VReg, &.{branch.cond_branch.condition}),
                    .result = null,
                    .sema_type = null,
                });
            },
            .branch_target => {
                try self.emit(allocator, .{
                    .data = data,
                    .op = op,
                    .operands = &.{},
                    .result = null,
                    .sema_type = null,
                });
            },
            else => unreachable,
        }
    }

    pub fn emitElemLoad(
        self: *IglotIR,
        allocator: std.mem.Allocator,
        coll: inst.VReg,
        idx: inst.VReg,
        coll_type: tt.SemaType,
    ) !inst.VReg {
        const elem = self.current_fn.newVReg();
        switch (coll_type) {
            .array => |a| try self.emit(allocator, .{
                .op = if (a.size == .dynamic) .dyn_array_get else .array_get,
                .data = .{ .index = idx },
                .operands = try allocator.dupe(inst.VReg, &.{coll}),
                .result = elem,
                .sema_type = coll_type.array.element_type.*,
            }),
            .string => try self.emit(allocator, .{
                .op = .string_get,
                .data = .{ .index = idx },
                .operands = try allocator.dupe(inst.VReg, &.{coll}),
                .result = elem,
                .sema_type = .char,
            }),
            else => std.debug.panic("emitElemLoad: not iterable", .{}),
        }
        return elem;
    }

    pub fn addGlobal(self: *Self, allocator: std.mem.Allocator, global_name: []const u8, sema_type: tt.SemaType) !inst.GlobalRef {
        const id: u32 = @intCast(self.module.globals.items.len);
        try self.module.globals.append(allocator, .{ .name = global_name, .sema_type = sema_type });
        const ref = inst.GlobalRef{ .id = id };
        try self.global_symtab.put(allocator, global_name, ref);
        return ref;
    }

    /// descriptor id for a struct type, created on first use. keyed by name,
    /// same as SemaType.eql. the descriptor holds the field names so debug
    /// output and runtime printing can show them.
    pub fn internStruct(self: *Self, allocator: std.mem.Allocator, s: *tt.SemaType.Struct) !u32 {
        if (self.struct_ids.get(s.name)) |id| return id;

        const id: u32 = @intCast(self.module.struct_descs.items.len);
        const names = try allocator.alloc([]const u8, s.fields.len);
        for (s.fields, names) |f, *n| n.* = f.name;

        try self.module.struct_descs.append(allocator, .{ .name = s.name, .field_names = names });
        try self.struct_ids.put(allocator, s.name, id);
        return id;
    }

    pub fn goToBlock(self: *Self, block: *BasicBlock) void {
        self.current_block = block;
    }

    pub fn pushLoopContext(self: *Self, allocator: std.mem.Allocator, ctx: LoopContext) !void {
        try self.loop_stack.append(allocator, ctx);
    }

    pub fn popLoopContext(self: *Self) void {
        _ = self.loop_stack.pop();
    }

    pub fn symbolName(self: *Self, allocator: std.mem.Allocator, id: u32, name: []const u8) ![]const u8 {
        if (self.entry_module == id and std.mem.eql(u8, name, "main")) return name;
        const mangled = try allocator.print("iglot_m{d}__{s}", .{ id, name });
        return mangled;
    }
};
