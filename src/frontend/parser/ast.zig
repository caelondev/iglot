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
//!
//! This module defines the abstract syntax tree (AST) used to represent
//! parsed Iglot source code.
//!
//! `Node` is the common root of the AST and associates an expression or
//! statement with its source span. Nodes retain their source-location
//! information so that later compiler stages can report diagnostics
//! against the original source.
//!
//! Expressions represent values produced by evaluating source code,
//! including integer, floating-point, string, and boolean literals.
//!
//! Statements represent complete language constructs. An
//! `ExpressionStatement` wraps an expression when it is used as a
//! standalone statement.
//!
//! The AST is composed of tagged unions, allowing compiler stages such as
//! semantic analysis and code generation to recursively inspect the kind
//! of each expression or statement without relying on runtime type
//! information.

const std = @import("std");
const tokens = @import("../lexer/tokens.zig");

pub const Program = struct {
    module_header: ModuleHeader,
    imports: []Import,
    body: []Statement,
};

pub const Import = struct {
    // segments of a module path
    path: []const IdentifierExpression,
    alias: ?[]const u8,
    from_root: bool,
    /// span of the `@/` prefix, only set when from_root
    root_span: ?tokens.Span,
    span: tokens.Span,

    pub fn bindingName(self: *Import) []const u8 {
        return self.alias orelse self.path[self.path.len - 1].value;
    }
};

pub const ModuleHeader = struct {
    name: []const u8,
    span: tokens.Span,
};

pub const Node = struct {
    span: tokens.Span,
    kind: Kind,

    pub const Kind = union(enum) {
        expression: Expression,
        statement: Statement,
    };
};

pub const TypeExpression = struct {
    span: tokens.Span,
    mutability: Mutability,
    kind: union(enum) {
        identifier: []const u8,
        final: *TypeExpression,
        constant: *TypeExpression,
        nullable: *TypeExpression,
        function: struct {
            parameters: []*TypeExpression,
            return_type: *TypeExpression,
        },
        array: struct {
            size: ArraySize,
            element_type: *TypeExpression,
        },
        member: MemberAccess,
    },

    pub const ArraySize = union(enum) {
        expr: *Expression,
        infer, // [_]T{ ... }; for literals
        dynamic, // [dyn]T
    };

    pub const Mutability = enum {
        mutable,
        constant,
        final,

        // functions previously use `final` so
        // u cannot accidentally reassign it to another value
        function,
        @"struct",
    };

    pub const MemberAccess = struct {
        object: *TypeExpression,
        property: IdentifierExpression,
    };
};

pub const Expression = struct {
    span: tokens.Span,
    expr: ExpressionKind,

    pub const ExpressionKind = union(enum) {
        // literals
        integer: IntegerExpression,
        wide_integer: WideIntegerExpression,
        float: FloatExpression,
        string: StringExpression,
        char: CharExpression,
        identifier: IdentifierExpression,

        // le regular expressions
        binary: BinaryExpression,
        unary: UnaryExpression,
        assignment: AssignmentExpression,
        array: ArrayExpression,
        bare_brace: BareBraceExpression,
        index_expr: IndexExpression,
        member: MemberExpression,
        call: CallExpression,
        break_expr: BreakExpression,
        continue_expr: ContinueExpression,
        return_expr: ReturnExpression,
        block_expr: BlockExpression,
        prop_expr: PropagateExpression,
        generic_inst: GenericInstance,
    };
};

pub const Statement = struct {
    span: tokens.Span,
    kind: union(enum) {
        expression: ExpressionStatement,
        variable_declaration: VariableDeclarationStatement,
        function_decl: FunctionDeclarationStatement,
        if_stmt: IfStatement,
        scoped: ScopedStatement,
        loop: LoopStatement,
        struct_decl: StructDeclarationStatement,
        switch_stmt: SwitchStatement,
        visibility_stmt: VisibilityStatement,
        while_stmt: WhileStatement,
        for_stmt: ForStatement,
        impl_stmt: ImplStatement,
    },
};

// EXPRESSIONS

pub const WideIntegerExpression = struct {
    value: i128,
};

pub const IntegerExpression = struct {
    value: i128,
};

pub const FloatExpression = struct {
    value: f64,
};

pub const CharExpression = struct {
    value: []const u8,
};

pub const StringExpression = struct {
    value: []const u8,
};

pub const IdentifierExpression = struct {
    value: []const u8,
    span: tokens.Span,
};

pub const BinaryExpression = struct {
    left: *const Expression,
    right: *const Expression,
    operator: tokens.TokenKind,
};

pub const AssignmentExpression = struct {
    assignee: *const Expression,
    value: *const Expression,
};

pub const VariableDeclarationStatement = struct {
    identifier: IdentifierExpression,
    type: ?TypeExpression,
    value: *Expression,
    span: tokens.Span,
};

pub const UnaryExpression = struct {
    operator: tokens.TokenKind,
    rhs: *Expression,
};

pub const ArrayExpression = struct {
    element_type: TypeExpression,
    elements: []*Expression,
};

pub const CallExpression = struct {
    callee: *Expression,
    callee_kind: CalleeKind,
    arguments: []*Expression,

    pub const CalleeKind = enum { builtin, defined };
};

pub const BareBraceExpression = struct {
    body: Body,

    pub const Body = union(enum) {
        empty,
        positional: []*Expression,
        named: []FieldInit,
    };

    pub const FieldInit = struct {
        name: tokens.Token,
        value: *Expression,
    };
};

pub const IndexExpression = struct {
    left: *Expression,
    index: *Expression,
};

pub const StructLiteral = struct {
    name: IdentifierExpression,
    fields: []StructInitializer,

    pub const StructInitializer = struct {
        name: IdentifierExpression,
        value: *Expression,
    };
};

pub const MemberExpression = struct {
    object: *Expression,
    property: union(enum) {
        null_unwrap,
        ident: IdentifierExpression,
    },
};

pub const ReturnExpression = struct {
    return_value: ?*Expression,
    span: tokens.Span,
};

pub const BreakExpression = struct {
    span: tokens.Span,
};

pub const ContinueExpression = struct {
    span: tokens.Span,
};

pub const PropagateExpression = struct {
    label: IdentifierExpression,
    value: *Expression,
    span: tokens.Span,
};

pub const BlockExpression = struct {
    label: IdentifierExpression,
    body: ScopedStatement,
    span: tokens.Span,
};

pub const GenericInstance = struct {
    callee: *Expression,
    type_args: []TypeExpression,
};

// STATEMENTS

pub const ExpressionStatement = struct {
    expression: Expression,
    span: tokens.Span,
};

pub const FunctionDeclarationStatement = struct {
    identifier: IdentifierExpression,
    generics: []IdentifierExpression,
    parameters: []FunctionParameter,
    body: BlockStatement,
    return_type: TypeExpression,
    span: tokens.Span,
};

pub const FunctionParameter = struct {
    identifier: IdentifierExpression,
    param_type: TypeExpression,
    span: tokens.Span,
};

pub const BlockStatement = struct {
    span: tokens.Span,
    statements: []Statement,
};

pub const IfStatement = struct {
    condition: *Expression,
    consequence: *Statement,
    alternative: ?*Statement,
};

pub const ScopedStatement = struct {
    span: tokens.Span,
    statements: []Statement,
};

pub const LoopStatement = struct {
    body: ScopedStatement,
};

pub const StructDeclarationStatement = struct {
    name: IdentifierExpression,
    fields: []StructField,
    span: tokens.Span,

    pub const StructField = struct {
        name: IdentifierExpression,
        type_expr: TypeExpression,
        span: tokens.Span,
    };
};

pub const SwitchStatement = struct {
    scrutinee: Expression,
    prongs: []Prong,
    span: tokens.Span,

    pub const Prong = struct {
        pattern: Pattern,
        body: Body,
        span: tokens.Span,
    };

    pub const Pattern = union(enum) {
        expr: Expression,
        default,
    };

    pub const Body = union(enum) {
        expr: Expression,
        body: ScopedStatement,
        span: tokens.Span,
    };
};

pub const VisibilityStatement = struct {
    body: *Statement,
    span: tokens.Span,
};

pub const WhileStatement = struct {
    condition: Expression,
    body: *Statement,
    span: tokens.Span,
};

pub const ForRange = struct {
    start: Expression,
    end: Expression,
    inclusive: bool,
};

pub const ForIterable = union(enum) {
    range: ForRange,
    expr: Expression,
};

pub const ForStatement = struct {
    index: ?IdentifierExpression,
    value: IdentifierExpression,
    iterable: ForIterable,
    body: *Statement,
    span: tokens.Span,
};

pub const MethodDeclaration = struct {
    // invariant: if kind == .instance, func.parameters[0] is `self :: target`,
    // injected by the parser. sema and codegen rely on this.
    func: FunctionDeclarationStatement,
    kind: MethodKind,

    pub const MethodKind = enum {
        instance,
        static,
    };
};

pub const ImplStatement = struct {
    target: TypeExpression,
    methods: []MethodDeclaration,
    type_params: []IdentifierExpression,
    span: tokens.Span,
};
