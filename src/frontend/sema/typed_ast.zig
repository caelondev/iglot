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

const ast = @import("../../frontend/parser/ast.zig");
const tt = @import("type_table.zig");
const tokens = @import("../lexer/tokens.zig");

pub const TypedProgram = struct {
    module_id: u32,
    body: []TypedStmt,
};

pub const TypedStmt = union(enum) {
    expression: TypedExpressionStmt,
    function_decl: TypedFunctionDeclarationStatement,
    struct_decl: TypedStructDeclarationStatement,
    block: TypedBlockStatement,
    scoped: TypedScopedStatement,
    if_stmt: TypedIfStatement,
    variable_declaration: TypedVariableDeclaration,
    loop: TypedLoopStatement,
    while_stmt: TypedWhileStatement,
    for_stmt: TypedForStatement,
};

pub const TypedExpressionStmt = struct {
    typed: *TypedExpr,
};

pub const TypedIdentifier = struct {
    value: []const u8,
    mutability: ast.TypeExpression.Mutability,
};

pub const TypedBinaryExpr = struct {
    left: *TypedExpr,
    right: *TypedExpr,
    operator: tokens.TokenKind,
};

pub const TypedUnaryExpr = struct {
    rhs: *TypedExpr,
    operator: tokens.TokenKind,
};

pub const TypedVariableDeclaration = struct {
    identifier: ast.IdentifierExpression,
    sema_type: tt.SemaType,
    value: *TypedExpr,
    is_public: bool = false,
};

pub const TypedStructDeclarationStatement = struct {
    name: ast.IdentifierExpression,
    fields: []tt.SemaType.Struct.Field,
    is_public: bool = false,
};

pub const TypedStructInitializationExpression = struct {
    fields: []*TypedExpr,
};

pub const TypedAssignment = struct {
    assignee: *TypedExpr,
    value: *TypedExpr,
};

pub const Root = struct { name: []const u8, span: tokens.Span };

pub const Place = union(enum) {
    value,
    place: struct {
        mutability: ast.TypeExpression.Mutability,
        projected: bool = false, // true once we've gone through an index (a[0], a[0][1])
        root: ?Root, // null when mutability doesn't come from a named binding. (e.g. a direct index to an array lit)
    },
};

pub const TypedExpr = struct {
    span: tokens.Span,
    sem_type: tt.SemaType,
    place: Place = .value,
    kind: union(enum) {
        integer: ast.IntegerExpression,
        wide_integer: ast.WideIntegerExpression,
        float: ast.FloatExpression,
        double: TypedDoubleExpr,
        string: ast.StringExpression,
        char: ast.CharExpression,
        identifier: TypedIdentifier,
        binary: TypedBinaryExpr,
        unary: TypedUnaryExpr,
        assignment: TypedAssignment,
        call: TypedCallExpr,
        array: TypedArrayExpr,
        index: TypedIndexExpr,
        struct_init: TypedStructInitializationExpression,
        member: TypedMemberExpr,
        builtin_member: TypedBuiltinMember,
        null_unwrap: TypedNullUnwrap,
        module_ref: TypedModuleRef,
        break_expr: ast.BreakExpression,
        continue_expr: ast.ContinueExpression,
        return_expr: TypedReturnExpression,
        block_expr: TypedBlockExpr,
        prop_expr: TypedPropExpr,
        bound_method: TypedBoundMethod,
    },
};

pub const TypedBoundMethod = struct {
    receiver: *TypedExpr,
    function: *TypedExpr,
};

pub const TypedDoubleExpr = struct {
    value: f64,
};

pub const TypedBlockExpr = struct {
    name: []const u8,
    body: TypedScopedStatement,
    sema_type: tt.SemaType,
    yields: bool,
    span: tokens.Span,
};

pub const TypedPropExpr = struct {
    label: []const u8,
    value: *TypedExpr,
    sema_type: tt.SemaType,
    span: tokens.Span,
};

pub const TypedModuleRef = struct {
    module_id: u32,
    name: []const u8,
};

pub const TypedNullUnwrap = struct {
    left: *TypedExpr,
};

pub const TypedMemberExpr = struct {
    object: *TypedExpr,
    property: TypedIdentifier,
};

pub const TypedCallExpr = struct {
    callee: *TypedExpr,
    callee_kind: ast.CallExpression.CalleeKind,
    arguments: []*TypedExpr,
    sema_type: tt.SemaType,
};

pub const TypedArrayExpr = struct {
    elements: []*TypedExpr,
    sema_type: tt.SemaType,
};

pub const TypedIndexExpr = struct {
    left: *TypedExpr,
    index: *TypedExpr,
    sema_type: tt.SemaType,
};

pub const TypedFunctionParameter = struct {
    identifier: ast.IdentifierExpression,
    param_type: tt.SemaType,
    span: tokens.Span,
};

pub const TypedBlockStatement = struct {
    typed_stmts: []TypedStmt,
};

pub const TypedFunctionDeclarationStatement = struct {
    identifier: ast.IdentifierExpression,
    parameters: []TypedFunctionParameter,
    body: TypedBlockStatement,
    return_type: tt.SemaType,
    is_public: bool = false,
    span: tokens.Span,
};

pub const TypedReturnExpression = struct {
    return_value: ?*TypedExpr,
    return_value_type: tt.SemaType,
    span: tokens.Span,
};

pub const TypedIfStatement = struct {
    condition: *TypedExpr,
    consequence: *TypedStmt,
    alternative: ?*TypedStmt,
};

pub const TypedScopedStatement = struct {
    typed_stmts: []TypedStmt,
};

pub const TypedLoopStatement = struct {
    body: TypedScopedStatement,
};

pub const TypedWhileStatement = struct {
    condition: *TypedExpr,
    body: *TypedStmt,
    span: tokens.Span,
};

pub const BuiltinMember = enum { count };
pub const TypedBuiltinMember = struct {
    object: *TypedExpr,
    member: BuiltinMember,
};

pub const TypedForRange = struct {
    start: *TypedExpr,
    end: *TypedExpr,
    inclusive: bool,
};

pub const IterableKind = enum { array, string };

pub const TypedCollection = struct {
    value: *TypedExpr,
    kind: IterableKind,
};

pub const TypedForIterable = union(enum) {
    range: TypedForRange,
    collection: TypedCollection,
};

pub const TypedForStatement = struct {
    index: ?ast.IdentifierExpression,
    value: ast.IdentifierExpression,
    value_type: tt.SemaType,
    iterable: TypedForIterable,
    body: *TypedStmt,
    span: tokens.Span,
};
