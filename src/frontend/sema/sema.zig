//! TODO: evalConstInt should distinguish why it failed, instead of returning null for everything
//! - add kinds: ArraySizeOverflow, ArraySizeDivByZero
//! - resolveArraySize maps each variant to its own diagnostic

const std = @import("std");
const IglotDiagnostic = @import("../../diagnostics/diagnostics.zig").IglotDiagnostic;
const tt = @import("type_table.zig");
const ast = @import("../parser/ast.zig");
const typed_ast = @import("typed_ast.zig");
const Span = @import("../lexer/tokens.zig").Span;
const TypeEntry = @import("type_table.zig").TypeEntry;
const IglotModule = @import("../../driver/module.zig").IglotModule;

const builtins = @import("../../vm/builtins.zig");
const lookupBuiltin = @import("../../vm/builtins.zig").lookupBuiltin;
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

const validateFunctionDeclaration = @import("statements/validate_function_declaration.zig").validateFunctionDeclaration;
const validateVariableDeclaration = @import("statements/validate_variable_declaration_expr.zig").validateVariableDeclaration;
const validateStructDeclaration = @import("statements/validate_struct_declaration.zig").validateStructDeclaration;
const validateReturnExpression = @import("expressions/validate_return_expression.zig").validateReturnExpression;
const validateIfStatement = @import("statements/validate_if_statement.zig").validateIfStatement;
const validateLoopStatement = @import("statements/validate_loop_statement.zig").validateLoopStatement;

const FunctionContext = struct {
    return_type: tt.SemaType,
};

pub const ModuleScope = struct {
    id: u32,
    name: []const u8,
    values: std.StringHashMapUnmanaged(TypeEntry) = .empty, // fns, top-level vars
    types: std.StringHashMapUnmanaged(TypeEntry) = .empty, // structs
};

const ModuleAccess = union(enum) {
    not_module,
    failed,
    ok: *typed_ast.TypedExpr,
};

pub const BlockExpressionContext = struct {
    name: []const u8,
    expected_type: ?tt.SemaType,
    result_type: ?tt.SemaType = null,
    yields: bool = false,
};

pub const IglotSemanticAnalyzer = struct {
    type_table: tt.TypeTable,
    block_expr_stack: std.ArrayList(BlockExpressionContext),
    diagnostics: std.ArrayList(IglotDiagnostic),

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
        };
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        self.type_table.deinit(allocator);
        self.diagnostics.deinit(allocator);
        self.imports.deinit(allocator);
    }

    pub fn analyzeModule(self: *Self, allocator: std.mem.Allocator, mod: IglotModule) !typed_ast.TypedProgram {
        const program = mod.program;

        const scope = try allocator.create(ModuleScope);
        scope.* = .{ .id = mod.id, .name = program.module_header.name };
        try self.modules.put(allocator, mod.id, scope);
        self.current_module = scope;

        self.type_table = try .init(allocator);
        self.imports = .empty;
        try self.initBuiltinIdentifiers(allocator);
        try builtins.initBuiltinTypes(allocator);

        for (program.imports, mod.deps) |*imp, dep| {
            const local = imp.bindingName();
            if (self.imports.contains(local)) {
                try self.reportError(allocator, .{
                    .span = imp.span,
                    .kind = .{
                        .IdentifierAlreadyExist = .{
                            .identifier = local,
                        },
                    },
                });
                continue;
            }

            try self.imports.put(allocator, local, self.modules.get(dep.id).?);
        }

        for (program.body) |*s| {
            if (s.kind == .struct_decl) try self.hoistDeclaration(allocator, s) orelse continue;
        }
        for (program.body) |*s| {
            if (s.kind != .struct_decl) try self.hoistDeclaration(allocator, s) orelse continue;
        }

        var body: std.ArrayList(typed_ast.TypedStmt) = .empty;
        for (program.body) |*stmt| {
            const typed = try self.scanTopLevelStatement(allocator, stmt) orelse continue;
            try body.append(allocator, typed);
        }

        for (program.body) |*s| switch (s.kind) {
            // TODO: skip private statements
            .function_decl => |f| if (self.type_table.lookupCurrentScope(f.identifier.value)) |e|
                try scope.values.put(allocator, f.identifier.value, e),
            .variable_declaration => |v| if (self.type_table.lookupCurrentScope(v.identifier.value)) |e|
                try scope.values.put(allocator, v.identifier.value, e),
            .struct_decl => |st| if (self.type_table.lookupTypeCurrentScope(st.name.value)) |e|
                try scope.types.put(allocator, st.name.value, e),
            else => {},
        };

        if (std.mem.eql(u8, mod.program.module_header.name, "main")) {
            var found_main = false;
            for (program.body) |*s| {
                if (found_main) break;
                if (s.kind == .function_decl) {
                    const fn_name = s.kind.function_decl.identifier.value;
                    if (std.mem.eql(u8, fn_name, "main")) found_main = true;
                }
            }

            if (!found_main) {
                try self.reportError(allocator, .{
                    .kind = .NoMainEntryPoint,
                    .span = mod.program.module_header.span,
                });
            }
        }
        return .{
            .module_id = scope.id,
            .body = try body.toOwnedSlice(allocator),
        };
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

    fn hoistDeclaration(self: *Self, allocator: std.mem.Allocator, stmt: *ast.Statement) !?void {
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

                const function_sem_type = try functionSemType(self, allocator, f) orelse return null;
                try self.type_table.declareIdentifier(allocator, f.identifier.value, .{
                    .span = f.span,
                    .sem_type = function_sem_type,
                    .mutability = .function,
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

    fn scanTopLevelStatement(self: *Self, allocator: std.mem.Allocator, stmt: *const ast.Statement) !?typed_ast.TypedStmt {
        switch (stmt.kind) {
            .variable_declaration => |*v| {
                const decl = try validateVariableDeclaration(self, allocator, v) orelse return null;
                return .{
                    .variable_declaration = decl,
                };
            },
            .struct_decl => |*s| {
                const decl = try validateStructDeclaration(self, allocator, s) orelse return null;
                return .{ .struct_decl = decl };
            },
            .function_decl => |*f| {
                const decl = try validateFunctionDeclaration(self, allocator, f) orelse return null;

                if (std.mem.eql(u8, decl.identifier.value, "main")) {
                    try self.validateMainFunctionSigniture(allocator, decl) orelse return null;
                }
                return .{
                    .function_decl = decl,
                };
            },
            else => {
                try self.reportError(allocator, .{
                    .kind = .IllegalTopLevelStatement,
                    .span = stmt.span,
                });

                return null;
            },
        }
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
            .identifier => |i| blk: {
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
            .call => |*c| validateCallExpr(self, allocator, c, span),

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

    pub fn resolveModuleMember(self: *Self, allocator: std.mem.Allocator, m: *const ast.MemberExpression, span: Span) !ModuleAccess {
        if (m.object.expr != .identifier) return .not_module;
        const namespace = m.object.expr.identifier.value;

        // shadowed by a variable
        if (self.type_table.lookupIdentifier(namespace) != null) return .not_module;
        const target = self.imports.get(namespace) orelse return .not_module;

        const member = switch (m.property) {
            .ident => |p| p.value,
            else => return .not_module,
        };

        const entry = target.values.get(member) orelse {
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

        const node = try allocator.create(typed_ast.TypedExpr);
        node.* = .{
            .span = span,
            .sem_type = entry.sem_type,
            .place = .{
                .place = .{
                    .mutability = entry.mutability,
                    .root = .{ .name = member, .span = span },
                },
            },
            .kind = .{
                .module_ref = .{
                    .module_id = target.id,
                    .name = member,
                },
            },
        };
        return .{ .ok = node };
    }

    pub const ModuleTypeAccess = union(enum) {
        ok: tt.SemaType,
        failed,
        not_module,
    };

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

                return self.evalConstInt(decl.init_expr.?);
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
            .return_expr,
            .continue_expr,
            .prop_expr,
            .block_expr,
            => null,
        };
    }

    pub fn reportError(self: *Self, allocator: std.mem.Allocator, diagnostic: IglotDiagnostic) !void {
        if (diagnostic.severity == .err) self.errors += 1;
        try self.diagnostics.append(allocator, diagnostic);
    }
};
