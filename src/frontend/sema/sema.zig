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
//! TODO: evalConstInt should distinguish why it failed, instead of returning null for everything
//! - add kinds: ArraySizeOverflow, ArraySizeDivByZero
//! - resolveArraySize maps each variant to its own diagnostic

const std = @import("std");
const tt = @import("type_table.zig");
const ast = @import("../parser/ast.zig");
const typed_ast = @import("typed_ast.zig");
const generics = @import("generics.zig");

const Span = @import("../lexer/tokens.zig").Span;
const TypeEntry = @import("type_table.zig").TypeEntry;
const IglotModule = @import("../../driver/module.zig").IglotModule;
const IglotDiagnostic = @import("../../diagnostics/diagnostics.zig").IglotDiagnostic;

const builtins = @import("../../runtime/builtins.zig");
const lookupBuiltin = @import("../../runtime/builtins.zig").lookupBuiltin;
const checkArrayLen = @import("expressions/validate_array_expr.zig").checkArrayLen;

const validateBinaryExpr = @import("expressions/validate_binary_expr.zig").validateBinaryExpr;
const validateUnaryExpr = @import("expressions/validate_unary_expr.zig").validateUnaryExpr;
const validateAssignmentExpr = @import("expressions/validate_assignment_expr.zig").validateAssignmentExpr;
const validateArrayExpr = @import("expressions/validate_array_expr.zig").validateArrayExpr;
const validateBareBrace = @import("expressions/validate_bare_brace_expr.zig").validateBareBraceExpr;
const validateIndexExpr = @import("expressions/validate_index_expr.zig").validateIndexExpr;
const validateMemberExpr = @import("expressions/validate_member_expr.zig").validateMemberExpr;
const validateCallExpr = @import("expressions/validate_call_expr.zig").validateCallExpr;
const validateBreakExpression = @import("expressions/validate_break_expr.zig").validateBreakExpression;
const validateContinueExpression = @import("expressions/validate_continue_expr.zig").validateContinueExpression;
const validateBlockExpression = @import("expressions/validate_block_expr.zig").validateBlockExpression;
const validatePropExpression = @import("expressions/validate_prop_expr.zig").validatePropExpression;
const validateGenericInstExpression = @import("expressions/validate_generic_inst.zig").validateGenericInstExpr;

const validateFunctionDeclaration = @import("statements/validate_function_declaration.zig").validateFunctionDeclaration;
const validateVariableDeclaration = @import("statements/validate_variable_declaration_expr.zig").validateVariableDeclaration;
const validateStructDeclaration = @import("statements/validate_struct_declaration.zig").validateStructDeclaration;
const validateReturnExpression = @import("expressions/validate_return_expression.zig").validateReturnExpression;
const validateIfStatement = @import("statements/validate_if_statement.zig").validateIfStatement;
const validateLoopStatement = @import("statements/validate_loop_statement.zig").validateLoopStatement;
const validateWhileStatement = @import("statements/validate_while_stmt.zig").validateWhileStatement;
const validateForStatement = @import("statements/validate_for_statement.zig").validateForStatement;

const FunctionContext = struct {
    return_type: tt.SemaType,
};

const GlobalInfo = struct {
    stmt: *const ast.Statement,
    module: IglotModule,
    is_public: bool,
    state: enum { unresolved, resolving, done, failed } = .unresolved,
};

pub const OrderedGlobal = struct {
    module_id: u32,
    stmt: *typed_ast.TypedStmt,
};

const TopLevelItem = struct {
    stmt: *const ast.Statement,
    is_public: bool,
};

pub const MethodInfo = struct {
    mangled_name: []const u8,
    kind: ast.MethodDeclaration.MethodKind,
    decl: *const ast.FunctionDeclarationStatement,
    module: *ModuleScope,
    span: Span,
};

pub const ModuleScope = struct {
    id: u32,
    name: []const u8,
    diagnostic_src_file: IglotDiagnostic.SourceFile,
    values: std.StringHashMapUnmanaged(*TypeEntry) = .empty, // fns, top-level vars
    types: std.StringHashMapUnmanaged(*TypeEntry) = .empty, // structs
    method_decls: std.ArrayList(*const ast.FunctionDeclarationStatement) = .empty,
    type_table: tt.TypeTable = undefined,
    imports: std.StringHashMapUnmanaged(*ModuleScope) = .empty,
    body: std.ArrayList(typed_ast.TypedStmt) = .empty,
    globals: std.StringHashMapUnmanaged(*GlobalInfo) = .empty,
    items: std.ArrayList(TopLevelItem) = .empty,
};

const ModuleAccess = union(enum) {
    not_module,
    failed,
    ok: *typed_ast.TypedExpr,
};

pub const ModuleEntry = union(enum) {
    not_module,
    failed,
    ok: Found,

    pub const Found = struct {
        entry: *TypeEntry,
        module: *ModuleScope,
        member: []const u8,
    };
};

pub const ModuleTypeAccess = union(enum) {
    ok: tt.SemaType,
    failed,
    not_module,
};

pub const BlockExpressionContext = struct {
    name: []const u8,
    expected_type: ?tt.SemaType,
    result_type: ?tt.SemaType = null,
    yields: bool = false,
};

pub const ModuleContext = struct {
    caller: *ModuleScope,
    target: *ModuleScope,
    blocks: std.ArrayList(BlockExpressionContext),
    loops: usize,
    fn_ctx: ?FunctionContext,
    hidden: tt.TypeTable.Hidden,
};

pub const IglotSemanticAnalyzer = struct {
    type_table: tt.TypeTable,
    block_expr_stack: std.ArrayList(BlockExpressionContext),
    diagnostics: std.ArrayList(IglotDiagnostic),
    global_order: std.ArrayList(OrderedGlobal),
    methods: std.StringHashMapUnmanaged(MethodInfo) = .empty,
    generic_instances: std.StringHashMapUnmanaged(*generics.GenericInstance) = .empty,

    current_module: ?*ModuleScope,
    current_function_ctx: ?FunctionContext,
    loop_depth: usize,
    errors: u32,
    modules: std.AutoHashMapUnmanaged(u32, *ModuleScope),
    imports: std.StringHashMapUnmanaged(*ModuleScope),

    const Self = @This();
    pub fn init() Self {
        return Self{
            .block_expr_stack = .empty,
            .type_table = undefined,
            .diagnostics = .empty,
            .current_function_ctx = null,
            .current_module = null,
            .loop_depth = 0,
            .errors = 0,
            .modules = .empty,
            .imports = .empty,
            .global_order = .empty,
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.diagnostics.deinit(allocator);
        var it = self.modules.valueIterator();
        while (it.next()) |s| {
            s.*.type_table.deinit(allocator);
            s.*.imports.deinit(allocator);
        }
    }

    fn enter(self: *Self, mod: IglotModule) *ModuleScope {
        const scope = self.modules.get(mod.id).?;
        self.current_module = scope;
        self.type_table = scope.type_table;
        self.imports = scope.imports;
        return scope;
    }

    fn load(self: *Self, scope: *ModuleScope) void {
        self.current_module = scope;
        self.type_table = scope.type_table;
        self.imports = scope.imports;
    }

    fn leave(self: *Self, scope: *ModuleScope) void {
        scope.imports = self.imports;
        scope.type_table = self.type_table;
    }

    /// run `something` as `target`: its tables, its imports, its diagnostic file,
    /// none of the caller's locals or per-function state.
    pub fn swapToModule(self: *Self, allocator: std.mem.Allocator, target: *ModuleScope) !ModuleContext {
        const caller = self.current_module.?;
        if (caller != target) {
            self.leave(caller);
            self.load(target);
        }
        errdefer if (caller != target) {
            self.leave(target);
            self.load(caller);
        };

        const ctx: ModuleContext = .{
            .caller = caller,
            .target = target,
            .blocks = self.block_expr_stack,
            .loops = self.loop_depth,
            .fn_ctx = self.current_function_ctx,
            .hidden = try self.type_table.hideToGlobal(allocator),
        };

        self.block_expr_stack = .empty;
        self.loop_depth = 0;
        self.current_function_ctx = null;
        return ctx;
    }

    pub fn returnModule(self: *Self, allocator: std.mem.Allocator, ctx: ModuleContext) void {
        self.current_function_ctx = ctx.fn_ctx;
        self.loop_depth = ctx.loops;
        self.block_expr_stack = ctx.blocks;
        self.type_table.restoreHidden(allocator, ctx.hidden);
        if (ctx.caller != ctx.target) {
            self.leave(ctx.target);
            self.load(ctx.caller);
        }
    }

    pub fn declareModule(self: *Self, allocator: std.mem.Allocator, mod: IglotModule) !void {
        const scope = try allocator.create(ModuleScope);
        scope.* = .{
            .id = mod.id,
            .name = mod.program.module_header.name,
            .diagnostic_src_file = .{
                .path = mod.path,
                .source = mod.source,
            },
        };
        scope.type_table = try .init(allocator);
        try self.modules.put(allocator, mod.id, scope);

        _ = self.enter(mod);
        defer self.leave(scope);

        try self.initBuiltinIdentifiers(allocator);
        try builtins.initBuiltinTypes(allocator);
        try self.collectTopLevel(allocator, scope, mod.program.body);

        for (scope.items.items) |*i| {
            const s = i.stmt;
            if (s.kind != .struct_decl) continue;
            try self.hoistDeclaration(allocator, s) orelse continue;
            const decl = s.kind.struct_decl;
            const entry = self.type_table.lookupTypeCurrentScope(decl.name.value).?;
            entry.is_public = i.is_public;
            try scope.types.put(allocator, decl.name.value, self.type_table.lookupTypeCurrentScope(decl.name.value).?);
        }

        for (scope.items.items) |*i| {
            const s = i.stmt;
            if (s.kind != .variable_declaration) continue;
            const name = s.kind.variable_declaration.identifier.value;
            if (scope.globals.contains(name)) {
                try self.reportError(allocator, .{ .span = s.span, .kind = .{ .IdentifierAlreadyExist = .{ .identifier = name } } });
                continue;
            }
            const g = try allocator.create(GlobalInfo);
            g.* = .{ .stmt = s, .module = mod, .is_public = i.is_public };
            try scope.globals.put(allocator, name, g);
        }
    }

    pub fn bindImports(self: *Self, allocator: std.mem.Allocator, mod: IglotModule) !void {
        const scope = self.enter(mod);
        defer self.leave(scope);

        for (mod.program.imports, mod.deps) |*imp, dep| {
            const name = imp.bindingName();
            if (scope.imports.contains(name)) {
                try self.reportError(allocator, .{
                    .span = imp.span,
                    .kind = .{ .IdentifierAlreadyExist = .{ .identifier = name } },
                });
                continue;
            }
            try self.imports.put(allocator, name, self.modules.get(dep.id).?);
        }
    }

    pub fn resolveSigniture(self: *Self, allocator: std.mem.Allocator, mod: IglotModule) !void {
        const scope = self.enter(mod);
        defer self.leave(scope);

        for (scope.items.items) |*i| {
            const s = i.stmt;
            if (s.kind != .struct_decl) continue;
            const typed = try self.scanTopLevelStatement(allocator, i.stmt, i.is_public) orelse continue;
            try scope.body.append(allocator, typed);
        }

        for (scope.items.items) |*i| {
            const s = i.stmt;
            if (s.kind != .function_decl) continue;
            try self.hoistDeclaration(allocator, s) orelse continue;
            const decl = s.kind.function_decl;
            const entry = self.type_table.lookupCurrentScope(decl.identifier.value).?;
            entry.is_public = i.is_public;
            try scope.values.put(allocator, decl.identifier.value, self.type_table.lookupCurrentScope(decl.identifier.value).?);
        }

        for (scope.items.items) |*i| {
            const s = i.stmt;
            if (s.kind != .impl_stmt) continue;
            try self.registerImpl(allocator, scope, &i.stmt.kind.impl_stmt);
        }
    }

    pub fn checkGlobals(self: *Self, allocator: std.mem.Allocator, mod: IglotModule) !void {
        const scope = self.enter(mod);
        defer self.leave(scope);

        for (scope.items.items) |*i| {
            const s = i.stmt;
            if (s.kind != .variable_declaration) continue;
            _ = try self.resolveIfGlobal(allocator, scope, s.kind.variable_declaration.identifier.value, s.span);
        }
    }

    pub fn takeProgram(self: *Self, allocator: std.mem.Allocator, mod: IglotModule) !typed_ast.TypedProgram {
        const scope = self.modules.get(mod.id).?;
        return .{ .module_id = mod.id, .body = try scope.body.toOwnedSlice(allocator) };
    }

    pub fn checkBodies(self: *Self, allocator: std.mem.Allocator, mod: IglotModule) !void {
        const scope = self.enter(mod);
        defer self.leave(scope);

        var found_main = false;
        for (scope.items.items) |*i| {
            const s = i.stmt;
            if (s.kind != .function_decl) continue;
            if (std.mem.eql(u8, s.kind.function_decl.identifier.value, "main"))
                found_main = true;
            const typed = try scanTopLevelStatement(self, allocator, s, i.is_public) orelse continue;
            try scope.body.append(allocator, typed);
        }

        for (scope.method_decls.items) |decl| {
            var typed = try validateFunctionDeclaration(self, allocator, decl) orelse continue;
            typed.is_public = true;
            try scope.body.append(allocator, .{ .function_decl = typed });
        }

        if (std.mem.eql(u8, scope.name, "main") and !found_main) {
            try self.reportError(allocator, .{
                .kind = .NoMainEntryPoint,
                .span = mod.program.module_header.span,
            });
        }
    }

    pub fn resolveIfGlobal(self: *Self, allocator: std.mem.Allocator, target: *ModuleScope, name: []const u8, span: Span) anyerror!bool {
        const g = target.globals.get(name) orelse return true;
        switch (g.state) {
            .done => return true,
            .failed => return false,
            .resolving => {
                const notes = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                    .{
                        .note = .{
                            .message = "its initializer leads back to itself, so it has no starting value",
                        },
                    },
                });
                try self.reportError(allocator, .{
                    .span = span,
                    .kind = .{ .GlobalCycle = .{ .name = name } },
                    .annotations = notes,
                });
                return false;
            },
            .unresolved => {},
        }

        g.state = .resolving;
        const ctx = try self.swapToModule(allocator, target);
        defer self.returnModule(allocator, ctx);

        const typed = try allocator.create(typed_ast.TypedStmt);
        typed.* = try self.scanTopLevelStatement(allocator, g.stmt, g.is_public) orelse {
            g.state = .failed;
            return false;
        };

        if (self.type_table.lookupCurrentScope(name)) |e|
            try target.values.put(allocator, name, e);

        try self.global_order.append(allocator, .{ .module_id = target.id, .stmt = typed });
        g.state = .done;

        if (self.type_table.lookupCurrentScope(name)) |e| {
            var entry = e;
            entry.is_public = g.is_public;
            try target.values.put(allocator, name, entry);
        }
        return true;
    }
    pub fn functionSemType(sema: *Self, allocator: std.mem.Allocator, f: *const ast.FunctionDeclarationStatement) !?tt.SemaType {
        const ret_ptr = try allocator.create(tt.SemaType);
        ret_ptr.* = try tt.SemaType.fromTypeExpression(sema, allocator, f.return_type) orelse return null;

        const params = try allocator.alloc(*tt.SemaType, f.parameters.len);
        for (f.parameters, 0..) |param, i| {
            const p = try allocator.create(tt.SemaType);
            p.* = try tt.SemaType.fromTypeExpression(sema, allocator, param.param_type) orelse return null;
            params[i] = p;
        }

        return .{ .function = .{
            .parameters = params,
            .return_type = ret_ptr,
        } };
    }

    fn hoistDeclaration(self: *Self, allocator: std.mem.Allocator, stmt: *const ast.Statement) !?void {
        switch (stmt.kind) {
            .function_decl => |*f| {
                if (self.type_table.lookupCurrentScope(f.identifier.value)) |existing| {
                    const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                        .{
                            .note = .{
                                .message = "identifier declared here",
                                .span = existing.span,
                            },
                        },
                    });

                    try self.reportError(allocator, .{
                        .span = f.span,
                        .severity = .err,
                        .kind = .{
                            .IdentifierAlreadyExist = .{
                                .identifier = f.identifier.value,
                            },
                        },
                        .annotations = annotations,
                    });

                    return null;
                }

                if (f.generics.len > 0) {
                    for (f.generics, 0..) |g, i| {
                        if (tt.builtin_type_map.has(g.value)) {
                            try self.reportError(allocator, .{
                                .span = g.span,
                                .severity = .err,
                                .kind = .{ .GenericShadowsBuiltin = .{ .name = g.value } },
                            });
                            return null;
                        }

                        for (f.generics[0..i]) |prev| {
                            if (std.mem.eql(u8, prev.value, g.value)) {
                                try self.reportError(allocator, .{
                                    .span = g.span,
                                    .severity = .err,
                                    .kind = .{ .DuplicateGeneric = .{ .name = g.value } },
                                });
                                return null;
                            }
                        }
                    }

                    // a template has no signature until something instantiates it,
                    // so it only carries its decl
                    try self.type_table.declareIdentifier(allocator, f.identifier.value, .{
                        .span = f.span,
                        .sem_type = .err,
                        .mutability = .function,
                        .context = .{ .function_decl = f },
                    });
                    return;
                }

                const function_sem_type = try functionSemType(self, allocator, f) orelse return null;
                try self.type_table.declareIdentifier(allocator, f.identifier.value, .{
                    .span = f.span,
                    .sem_type = function_sem_type,
                    .mutability = .function,
                    .context = .{ .function_decl = f },
                });
            },
            .struct_decl => |s| {
                if (self.type_table.lookupTypeCurrentScope(s.name.value)) |existing| {
                    const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                        .{
                            .note = .{
                                .message = "identifier declared here",
                                .span = existing.span,
                            },
                        },
                    });

                    try self.reportError(allocator, .{
                        .span = s.span,
                        .severity = .err,
                        .kind = .{
                            .IdentifierAlreadyExist = .{
                                .identifier = s.name.value,
                            },
                        },
                        .annotations = if (existing.is_builtin) &.{} else annotations,
                    });

                    return null;
                }

                const decl = try allocator.create(tt.SemaType.Struct);
                decl.* = .{
                    .name = s.name.value,
                    .fields = &.{},
                    .module_id = self.current_module.?.id,
                    .name_index_map = .init(allocator),
                };

                try self.type_table.declareType(allocator, s.name.value, .{
                    .span = s.span,
                    .mutability = .@"struct",
                    .sem_type = .{ .@"struct" = decl },
                });
            },
            else => return,
        }
    }

    fn registerImpl(self: *Self, allocator: std.mem.Allocator, scope: *ModuleScope, stmt: *const ast.ImplStatement) !void {
        const target = try tt.SemaType.fromTypeExpression(self, allocator, stmt.target) orelse return;

        if (!isTypeImplementable(target)) {
            if (!isTypeImplementable(target)) {
                try self.reportError(allocator, .{
                    .span = stmt.target.span,
                    .kind = if (target == .array)
                        .FixedArrayImplTarget
                    else
                        .{ .InvalidImplTarget = .{ .found = target } },
                });
                return;
            }
        }

        for (stmt.methods) |*m| {
            const f = &m.func;
            const name = f.identifier.value;

            if (m.kind == .instance) {
                std.debug.assert(f.parameters.len > 0 and
                    std.mem.eql(u8, f.parameters[0].identifier.value, "self"));
            }

            if (target == .@"struct" and target.@"struct".name_index_map.contains(name)) {
                try self.reportError(allocator, .{
                    .span = f.identifier.span,
                    .kind = .{ .MethodShadowsField = .{
                        .struct_name = target.@"struct".name,
                        .name = name,
                    } },
                });
                continue;
            }

            const mangled = try self.mangleMethod(allocator, target, name);

            if (self.methods.get(mangled)) |existing| {
                const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                    .{ .note = .{
                        .message = "method declared here",
                        .span = existing.span,
                        .file = if (existing.module != scope) existing.module.diagnostic_src_file else null,
                    } },
                });
                try self.reportError(allocator, .{
                    .span = f.identifier.span,
                    .kind = .{ .DuplicateMethod = .{
                        .type_name = try std.fmt.allocPrint(allocator, "{f}", .{target}),
                        .name = name,
                    } },
                    .annotations = annotations,
                });
                continue;
            }

            const decl = try allocator.create(ast.FunctionDeclarationStatement);
            decl.* = f.*;
            decl.identifier.value = mangled;

            const sem = try functionSemType(self, allocator, decl) orelse continue;
            try self.type_table.declareIdentifier(allocator, mangled, .{
                .span = decl.span,
                .sem_type = sem,
                .mutability = .function,
            });
            const entry = self.type_table.lookupCurrentScope(mangled).?;
            entry.is_public = true;
            try scope.values.put(allocator, mangled, entry);

            try self.methods.put(allocator, mangled, .{
                .mangled_name = mangled,
                .kind = m.kind,
                .decl = decl,
                .module = scope,
                .span = f.identifier.span,
            });
            try scope.method_decls.append(allocator, decl);
        }
    }

    fn implMethodShadowsField(target: tt.SemaType, name: []const u8) bool {
        return switch (target) {
            .@"struct" => |s| s.name_index_map.contains(name),
            .err,
            .any,
            .void,
            .number,
            .bool,
            .char,
            .array,
            .constant,
            .double,
            .float,
            .function,
            .int,
            .noreturn,
            .null,
            .nullable,
            .string,
            .wideint,
            => false,
        };
    }

    fn isTypeImplementable(target: tt.SemaType) bool {
        return switch (target) {
            .err,
            .any,
            .void,
            .number,
            => false,

            .bool,
            .char,
            .@"struct",
            .array,
            .constant,
            .double,
            .float,
            .function,
            .int,
            .noreturn,
            .null,
            .nullable,
            .string,
            .wideint,
            => true,
        };
    }

    pub fn mangleMethod(self: *Self, allocator: std.mem.Allocator, target: tt.SemaType, name: []const u8) ![]const u8 {
        return switch (target) {
            .@"struct" => |s| try allocator.print("{s}.{f}@{s}", .{ self.modules.get(s.module_id).?.name, target, name }),

            .float,
            .any,
            .array,
            .bool,
            .char,
            .constant,
            .double,
            .err,
            .function,
            .int,
            .noreturn,
            .null,
            .nullable,
            .number,
            .string,
            .void,
            .wideint,
            => try allocator.print("{f}@{s}", .{ target, name }),
        };
    }

    fn scanTopLevelStatement(self: *Self, allocator: std.mem.Allocator, stmt: *const ast.Statement, is_public: bool) !?typed_ast.TypedStmt {
        switch (stmt.kind) {
            .variable_declaration => |*v| {
                var decl = try validateVariableDeclaration(self, allocator, v) orelse return null;
                decl.is_public = is_public;
                return .{
                    .variable_declaration = decl,
                };
            },
            .struct_decl => |*s| {
                var decl = try validateStructDeclaration(self, allocator, s) orelse return null;
                decl.is_public = is_public;
                return .{ .struct_decl = decl };
            },
            .function_decl => |*f| {
                var decl = try validateFunctionDeclaration(self, allocator, f) orelse return null;
                decl.is_public = is_public;

                if (std.mem.eql(u8, decl.identifier.value, "main")) {
                    try self.validateMainFunctionSigniture(allocator, decl) orelse return null;
                }
                return .{
                    .function_decl = decl,
                };
            },
            else => unreachable, // collectTopLevel should error
        }
    }

    fn isDeclaration(stmt: *const ast.Statement) bool {
        return switch (stmt.kind) {
            .function_decl, .struct_decl, .variable_declaration => true,
            else => false,
        };
    }

    fn collectTopLevel(self: *Self, allocator: std.mem.Allocator, scope: *ModuleScope, body: []const ast.Statement) !void {
        for (body) |*s| {
            switch (s.kind) {
                .visibility_stmt => |*v| switch (v.body.kind) {
                    .scoped => |*sc| for (sc.statements) |*inner|
                        try self.collectPublic(allocator, scope, inner),
                    else => try self.collectPublic(allocator, scope, v.body),
                },
                .impl_stmt => try scope.items.append(allocator, .{ .is_public = false, .stmt = s }),
                else => if (isDeclaration(s)) {
                    try scope.items.append(allocator, .{ .stmt = s, .is_public = false });
                } else {
                    try self.reportError(allocator, .{ .kind = .IllegalTopLevelStatement, .span = s.span });
                },
            }
        }
    }

    fn collectPublic(self: *Self, allocator: std.mem.Allocator, scope: *ModuleScope, stmt: *const ast.Statement) !void {
        if (stmt.kind == .visibility_stmt) {
            try self.reportError(allocator, .{
                .kind = .NestedVisibility,
                .span = stmt.span,
            });
            return;
        }
        if (!isDeclaration(stmt)) {
            try self.reportError(allocator, .{
                .kind = .VisibilityOnNonDeclaration,
                .span = stmt.span,
            });
            return;
        }

        try scope.items.append(allocator, .{ .is_public = true, .stmt = stmt });
    }

    pub fn initBuiltinIdentifiers(self: *Self, allocator: std.mem.Allocator) !void {
        try self.type_table.declareIdentifier(allocator, "true", .{
            .span = Span.empty(),
            .sem_type = .bool,
            .mutability = .constant,
        });
        try self.type_table.declareIdentifier(allocator, "false", .{
            .span = Span.empty(),
            .sem_type = .bool,
            .mutability = .constant,
        });
        try self.type_table.declareIdentifier(allocator, "null", .{
            .span = Span.empty(),
            .sem_type = .null,
            .mutability = .constant,
        });
    }

    pub fn validateStatement(self: *Self, allocator: std.mem.Allocator, stmt: *const ast.Statement) !?typed_ast.TypedStmt {
        switch (stmt.kind) {
            .expression => |*e| {
                const expr = try self.validateExpression(allocator, &e.expression, e.span, null) orelse return null;
                return .{
                    .expression = .{ .typed = expr },
                };
            },
            .function_decl => {
                try self.reportError(allocator, .{
                    .kind = .NestedFunctionDeclaration,
                    .span = stmt.span,
                });

                return null;
            },
            .impl_stmt => {
                try self.reportError(allocator, .{
                    .kind = .{ .IllegalInnerStatement = .{ .kind = "impl" } },
                    .span = stmt.span,
                });

                return null;
            },
            .variable_declaration => |*v| {
                const decl = try validateVariableDeclaration(self, allocator, v) orelse return null;
                return .{
                    .variable_declaration = decl,
                };
            },
            .if_stmt => |f| {
                const if_stmt = try validateIfStatement(self, allocator, &f) orelse return null;
                return .{
                    .if_stmt = if_stmt,
                };
            },
            .loop => |l| {
                const loop = try validateLoopStatement(self, allocator, &l) orelse return null;
                return .{
                    .loop = loop,
                };
            },
            .scoped => |s| {
                const scoped = try self.validateScopedStatement(allocator, &s) orelse return null;
                return .{ .scoped = scoped };
            },
            .visibility_stmt => {
                try self.reportError(allocator, .{ .kind = .VisibilityOutsideTopLevel, .span = stmt.span });
                return null;
            },
            .while_stmt => |ws| {
                const s = try validateWhileStatement(self, allocator, &ws) orelse return null;
                return .{ .while_stmt = s };
            },
            .for_stmt => |*f| {
                const s = try validateForStatement(self, allocator, f) orelse return null;
                return .{ .for_stmt = s };
            },
            .struct_decl => unreachable,
            .switch_stmt => unreachable,
        }
    }

    pub fn validateBlockStatement(self: *Self, allocator: std.mem.Allocator, block: *const ast.BlockStatement) !?typed_ast.TypedBlockStatement {
        var stmts: std.ArrayList(typed_ast.TypedStmt) = .empty;

        for (block.statements) |*stmt| {
            const t_stmt = try self.validateStatement(allocator, stmt) orelse continue;
            try stmts.append(allocator, t_stmt);
        }

        return .{ .typed_stmts = try stmts.toOwnedSlice(allocator) };
    }

    pub fn validateScopedStatement(
        self: *Self,
        allocator: std.mem.Allocator,
        scoped: *const ast.ScopedStatement,
    ) anyerror!?typed_ast.TypedScopedStatement {
        var stmts: std.ArrayList(typed_ast.TypedStmt) = .empty;

        for (scoped.statements) |*stmt| {
            const typed = try self.validateStatement(allocator, stmt) orelse continue;
            try stmts.append(allocator, typed);
        }

        return .{
            .typed_stmts = try stmts.toOwnedSlice(allocator),
        };
    }

    pub fn validateExpression(
        self: *Self,
        allocator: std.mem.Allocator,
        expr: *const ast.Expression,
        span: Span,
        expected_type: ?tt.SemaType,
    ) !?*typed_ast.TypedExpr {
        const node = try self.validateExpressionInner(allocator, expr, span, expected_type) orelse return null;
        return node;
    }

    pub fn validateExpressionInner(
        self: *Self,
        allocator: std.mem.Allocator,
        expr: *const ast.Expression,
        span: Span,
        expected_type: ?tt.SemaType,
    ) !?*typed_ast.TypedExpr {
        return switch (expr.expr) {
            .float => |f| blk: {
                const sem_type = self.resolveFloatType(f.value, expected_type);
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = switch (sem_type) {
                    .double => .{
                        .span = span,
                        .sem_type = sem_type,
                        .kind = .{ .double = .{ .value = f.value } },
                    },
                    .float => .{
                        .span = span,
                        .sem_type = sem_type,
                        .kind = .{ .float = f },
                    },
                    else => unreachable,
                };
                break :blk node;
            },
            .integer => |i| blk: {
                if (expected_type) |et| if (et == .double or et == .float) {
                    const fv: f64 = @floatFromInt(@as(i64, @truncate(i.value)));
                    const st = self.resolveFloatType(fv, et);
                    const node = try allocator.create(typed_ast.TypedExpr);
                    node.* = switch (st) {
                        .double => .{
                            .span = span,
                            .sem_type = st,
                            .kind = .{ .double = .{ .value = fv } },
                        },
                        .float => .{
                            .span = span,
                            .sem_type = st,
                            .kind = .{ .float = .{ .value = fv } },
                        },
                        else => unreachable,
                    };
                    break :blk node;
                };
                const sem_type = try self.resolveIntegerType(allocator, i.value, span, expected_type) orelse return null;
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{ .span = span, .sem_type = sem_type, .kind = .{ .integer = i } };
                break :blk node;
            },
            .wide_integer => |i| blk: {
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{ .span = span, .sem_type = .wideint, .kind = .{ .wide_integer = i } };
                break :blk node;
            },
            .string => |s| blk: {
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{ .span = span, .sem_type = .string, .kind = .{ .string = s } };
                break :blk node;
            },
            .char => |c| blk: {
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{ .span = span, .sem_type = .char, .kind = .{ .char = c } };
                break :blk node;
            },
            .identifier => |i| blk: {
                if (self.type_table.lookupIdentifier(i.value) == null) {
                    if (!try self.resolveIfGlobal(allocator, self.current_module.?, i.value, span)) return null;
                }
                const ident_type = self.type_table.lookupIdentifier(i.value) orelse {
                    try self.reportError(allocator, .{
                        .span = span,
                        .kind = if (self.imports.contains(i.value))
                            .{ .NamespaceAsValue = .{ .name = i.value } }
                        else
                            .{ .UndefinedIdentifier = .{ .identifier = i.value } },
                    });
                    return null;
                };

                if (ident_type.context) |c| {
                    const decl = switch (c) {
                        .function_decl => |f| f,
                        else => unreachable,
                    };

                    if (decl.generics.len > 0) {
                        try self.reportError(allocator, .{
                            .span = i.span,
                            .kind = .{ .GenericRequiresTypeArgs = .{ .name = decl.identifier.value } },
                        });
                        return null;
                    }
                }

                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .span = span,
                    .sem_type = ident_type.sem_type,
                    .place = .{ .place = .{
                        .mutability = ident_type.mutability,
                        .root = .{ .name = i.value, .span = ident_type.span },
                    } },
                    .kind = .{
                        .identifier = .{ .value = i.value, .mutability = ident_type.mutability },
                    },
                };
                break :blk node;
            },
            .binary => |*b| validateBinaryExpr(self, allocator, b, span, expected_type),
            .unary => |*u| validateUnaryExpr(self, allocator, u, span, expected_type),
            .assignment => |*a| validateAssignmentExpr(self, allocator, a, span),
            .array => |*a| validateArrayExpr(self, allocator, a, span),
            .bare_brace => |*b| validateBareBrace(self, allocator, b, span, expected_type),
            .call => |*c| blk: {
                const node = try validateCallExpr(self, allocator, c, span) orelse return null;
                break :blk node;
            },

            .index_expr => |*i| validateIndexExpr(self, allocator, i, span),
            .member => |*m| switch (try self.resolveModuleMember(allocator, m, span)) {
                .not_module => validateMemberExpr(self, allocator, m, span),
                .failed => null,
                .ok => |node| node,
            },
            .break_expr => |*br| blk: {
                const b = try validateBreakExpression(self, allocator, br) orelse return null;
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .span = span,
                    .sem_type = expected_type orelse .noreturn,
                    .kind = .{
                        .break_expr = b,
                    },
                };
                break :blk node;
            },
            .continue_expr => |*c| blk: {
                const e = try validateContinueExpression(self, allocator, c) orelse return null;
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .span = span,
                    .sem_type = expected_type orelse .noreturn,
                    .kind = .{
                        .continue_expr = e,
                    },
                };
                break :blk node;
            },
            .return_expr => |r| blk: {
                const ret_expr = try validateReturnExpression(self, allocator, &r) orelse return null;
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .span = span,
                    .sem_type = if (expected_type) |e| e else .noreturn,
                    .kind = .{
                        .return_expr = ret_expr,
                    },
                };
                break :blk node;
            },
            .block_expr => |*b| blk: {
                const b_expr = try validateBlockExpression(self, allocator, b, expected_type) orelse return null;
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .span = span,
                    .sem_type = b_expr.sema_type,
                    .kind = .{ .block_expr = b_expr },
                };

                break :blk node;
            },
            .prop_expr => |*p| blk: {
                const p_expr = try validatePropExpression(self, allocator, p) orelse return null;
                const node = try allocator.create(typed_ast.TypedExpr);
                node.* = .{
                    .span = span,
                    .sem_type = if (expected_type) |e| e else .noreturn,
                    .kind = .{
                        .prop_expr = p_expr,
                    },
                };

                break :blk node;
            },
            .generic_inst => |*g| try validateGenericInstExpression(self, allocator, g) orelse return null,
        };
    }

    fn validateMainFunctionSigniture(self: *Self, allocator: std.mem.Allocator, decl: typed_ast.TypedFunctionDeclarationStatement) !?void {
        if (decl.return_type != .void) {
            try self.reportError(allocator, .{
                .kind = .{ .NonVoidMainReturnType = .{ .found = decl.return_type } },
                .span = decl.span,
            });
        }
    }

    fn resolveIntegerType(
        self: *Self,
        allocator: std.mem.Allocator,
        value: i128,
        span: Span,
        expected_type: ?tt.SemaType,
    ) !?tt.SemaType {
        if (expected_type) |t| {
            if (t == .wideint or t == .int) return t;
        }

        if (value < std.math.minInt(i64) or value > std.math.maxInt(i64)) {
            const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                .{
                    .help = .{
                        .message = "consider using a wideint by suffixing the literal with 'w' or using the \"wideint\" type",
                    },
                },
            });

            try self.reportError(allocator, .{
                .span = span,
                .severity = .err,
                .kind = .IntegerOverflow,
                .annotations = annotations,
            });
            return null;
        }

        return .int;
    }

    const TypeAccess = union(enum) {
        failed,
        not_type,
        ok: *typed_ast.TypedExpr,
    };

    pub fn resolveTypeByName(sema: *IglotSemanticAnalyzer, name: []const u8) ?tt.SemaType {
        if (tt.builtin_type_map.get(name)) |t| return t;
        if (sema.type_table.lookupType(name)) |t| return t.sem_type;
        return null;
    }
    pub fn resolveTypeMember(
        sema: *IglotSemanticAnalyzer,
        allocator: std.mem.Allocator,
        m: *const ast.MemberExpression,
        span: Span,
    ) !TypeAccess {
        if (m.object.expr != .identifier) return .not_type;
        const type_name = m.object.expr.identifier.value;

        if (sema.type_table.lookupIdentifier(type_name) != null) return .not_type;
        if (sema.imports.contains(type_name)) return .not_type;

        const prop = switch (m.property) {
            .ident => |p| p,
            .null_unwrap => return .not_type,
        };

        const target = sema.resolveTypeByName(type_name) orelse return .not_type;
        const mangled = try sema.mangleMethod(allocator, target, prop.value);
        const info = sema.methods.get(mangled) orelse {
            try sema.reportError(allocator, .{
                .span = prop.span,
                .kind = .{ .UnknownMethod = .{ .sem_type = target, .name = prop.value } },
            });

            return .failed;
        };

        const entry = info.module.values.get(info.mangled_name).?;
        const node = try allocator.create(typed_ast.TypedExpr);
        node.* = .{
            .span = span,
            .sem_type = entry.sem_type,
            .place = .value,
            .kind = .{ .module_ref = .{
                .module_id = info.module.id,
                .name = info.mangled_name,
            } },
        };
        return .{ .ok = node };
    }

    pub fn resolveModuleMember(self: *Self, allocator: std.mem.Allocator, m: *const ast.MemberExpression, span: Span) !ModuleAccess {
        const found = switch (try self.lookupModuleEntry(allocator, m, span)) {
            .not_module => return .not_module,
            .failed => return .failed,
            .ok => |f| f,
        };

        // a bare template has no signature, it needs type arguments
        if (found.entry.functionDecl()) |d| if (d.generics.len > 0) {
            try self.reportError(allocator, .{
                .span = span,
                .kind = .{ .GenericRequiresTypeArgs = .{ .name = d.identifier.value } },
            });
            return .failed;
        };

        const node = try allocator.create(typed_ast.TypedExpr);
        node.* = .{
            .span = span,
            .sem_type = found.entry.sem_type,
            .place = .{ .place = .{
                .mutability = found.entry.mutability,
                .root = .{ .name = found.member, .span = span },
            } },
            .kind = .{ .module_ref = .{ .module_id = found.module.id, .name = found.member } },
        };
        return .{ .ok = node };
    }

    pub fn lookupModuleEntry(self: *Self, allocator: std.mem.Allocator, m: *const ast.MemberExpression, span: Span) !ModuleEntry {
        if (m.object.expr != .identifier) return .not_module;
        const namespace = m.object.expr.identifier.value;

        // shadowed by a variable
        if (self.type_table.lookupIdentifier(namespace) != null) return .not_module;
        const target = self.imports.get(namespace) orelse return .not_module;

        const member = switch (m.property) {
            .ident => |p| p.value,
            else => return .not_module,
        };

        if (!try self.resolveIfGlobal(allocator, target, member, span)) return .failed;
        const entry = target.values.get(member) orelse {
            try self.reportError(allocator, .{
                .span = span,
                .kind = .{ .UnknownModuleMember = .{ .module = target.name, .name = member } },
            });
            return .failed;
        };

        if (!entry.is_public) {
            const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                .{ .note = .{
                    .message = "member declared here",
                    .span = entry.span,
                    .file = target.diagnostic_src_file,
                } },
            });
            try self.reportError(allocator, .{
                .kind = .{ .PrivateModuleMember = .{ .module = target.name, .name = member } },
                .span = m.property.ident.span,
                .annotations = annotations,
            });
            return .failed;
        }

        return .{ .ok = .{ .entry = entry, .module = target, .member = member } };
    }

    pub fn resolveModuleType(
        self: *Self,
        allocator: std.mem.Allocator,
        m: *const ast.TypeExpression.MemberAccess,
        span: Span,
    ) !ModuleTypeAccess {
        if (m.object.kind != .identifier) return .not_module;
        const namespace = m.object.kind.identifier;

        // no shadow check. variables live in the value namespace,
        // `x.Foo` in type position can only ever mean a module
        const target = self.imports.get(namespace) orelse return .not_module;

        const member = m.property.value;

        const entry = target.types.get(member) orelse {
            try self.reportError(allocator, .{
                .span = span,
                .kind = .{
                    .UnknownModuleMember = .{
                        .module = target.name,
                        .name = member,
                    },
                },
            });
            return .failed;
        };

        if (!entry.is_public) {
            const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                .{
                    .note = .{
                        .message = "member declared here",
                        .span = entry.span,
                    },
                },
            });
            try self.reportError(allocator, .{
                .kind = .{
                    .PrivateModuleMember = .{
                        .module = target.name,
                        .name = member,
                    },
                },
                .span = m.property.span,
                .annotations = annotations,
            });

            // we poison the entire access
            return .{ .ok = .err };
        }

        return .{ .ok = entry.sem_type };
    }

    fn resolveFloatType(self: *Self, value: f64, expected_type: ?tt.SemaType) tt.SemaType {
        _ = self;
        if (expected_type) |t| {
            if (t == .float or t == .double) return t;
        }

        if (value < -std.math.floatMax(f32) or value > std.math.floatMax(f32)) {
            return .double;
        }

        return .float;
    }

    pub fn resolveArraySize(
        self: *Self,
        allocator: std.mem.Allocator,
        e: *const ast.Expression,
        span: Span,
    ) !tt.SemaArraySize {
        const value = try self.evalConstInt(e) orelse {
            const annotations = try allocator.dupe(IglotDiagnostic.Annotation, &.{
                .{
                    .help = .{
                        .message = "array sizes are evaluated at compile time. use literals, arithmetic on them, or `const` identifiers with a constant initializer",
                    },
                },
            });

            // NOTE: error msg not final yet
            try self.reportError(allocator, .{
                .span = span,
                .kind = .ArraySizeNotConstant,
                .annotations = annotations,
            });
            return .unknown;
        };

        if (value < 0) {
            try self.reportError(allocator, .{
                .span = span,
                .kind = .{
                    .InvalidArraySize = .{
                        .value = value,
                    },
                },
            });
            return .unknown;
        }

        if (!try checkArrayLen(self, allocator, value, span)) return .unknown;

        return .{ .known = @intCast(value) };
    }

    pub fn evalConstInt(self: *Self, e: *const ast.Expression) !?i128 {
        return switch (e.expr) {
            .integer => |v| v.value,
            .identifier => |i| {
                const decl = self.type_table.lookupIdentifier(i.value) orelse return null;
                if (decl.mutability != .constant)
                    return null;

                const ctx = switch (decl.context.?) {
                    .constant_init => |exp| exp,
                    else => unreachable,
                };
                return self.evalConstInt(ctx);
            },
            .binary => |b| blk: {
                const l = try self.evalConstInt(b.left) orelse break :blk null;
                const r = try self.evalConstInt(b.right) orelse break :blk null;
                break :blk switch (b.operator) {
                    .plus => std.math.add(i128, l, r) catch null,
                    .minus => std.math.sub(i128, l, r) catch null,
                    .asterisk => std.math.mul(i128, l, r) catch null,
                    .slash => if (r == 0) null else @divTrunc(l, r),
                    else => null,
                };
            },
            .unary => |b| blk: {
                const v = try self.evalConstInt(b.rhs) orelse break :blk null;
                break :blk switch (b.operator) {
                    .minus => -v,
                    else => null,
                };
            },

            .wide_integer,
            .float,
            .string,
            .assignment,
            .call,
            .array,
            .bare_brace,
            .index_expr,
            .member,
            .break_expr,
            .generic_inst,
            .return_expr,
            .continue_expr,
            .prop_expr,
            .block_expr,
            .char,
            => null,
        };
    }

    pub fn reportError(self: *Self, allocator: std.mem.Allocator, diagnostic: IglotDiagnostic) !void {
        if (diagnostic.severity == .err) self.errors += 1;
        try self.diagnostics.append(allocator, diagnostic);
    }
};
