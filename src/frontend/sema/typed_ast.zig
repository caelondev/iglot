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
        identifier: TypedIdentifier,
        binary: TypedBinaryExpr,
        unary: TypedUnaryExpr,
        assignment: TypedAssignment,
        call: TypedCallExpr,
        array: TypedArrayExpr,
        index: TypedIndexExpr,
        struct_init: TypedStructInitializationExpression,
        member: TypedMemberExpr,
        null_unwrap: TypedNullUnwrap,
        module_ref: TypedModuleRef,
        break_expr: ast.BreakExpression,
        continue_expr: ast.ContinueExpression,
        return_expr: TypedReturnExpression,
        block_expr: TypedBlockExpr,
        prop_expr: TypedPropExpr,
        builtin_member: TypedBuiltinMember,
    },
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
