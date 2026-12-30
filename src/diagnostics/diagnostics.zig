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

const tokens = @import("../frontend/lexer/tokens.zig");
const std = @import("std");
const SemaType = @import("../frontend/sema/type_table.zig").SemaType;

pub const IglotDiagnostic = struct {
    span: tokens.Span,
    severity: Severity = .err,
    kind: Kind,
    annotations: []const Annotation = &.{},

    pub const SourceFile = struct { path: []const u8, source: []const u8 };

    pub const Severity = enum {
        err,
        warning,
    };

    pub const Indexable = enum { fixed_array, string, dynamic_array };

    pub const Kind = union(enum) {
        // Parser
        ParseIntegerOverflow,
        MissingRightHandSideExpression,
        InvalidLeftHandSideDeclaration,
        MissingType,
        RedundantFinal,
        RedundantConst,
        ExpectedToken: struct {
            expected: tokens.TokenKind,
            found: tokens.TokenKind,
        },
        UnexpectedToken: struct {
            found: tokens.TokenKind,
        },
        UnexpectedTokenInType: struct {
            found: tokens.TokenKind,
        },
        ArraySizeTypeInfer,
        IllegalArraySizeExpression,
        InvalidBuiltinCallee,
        ExpectedTypeArgument,
        EmptyTypeParameters,
        SelfTakesNoType,

        // Module Driver
        ModuleNameMismatch: struct { found: []const u8, file_name: []const u8 },
        ModuleNotFound: struct { name: []const u8 },
        ImportCycle: struct { name: []const u8 },
        RedundantRootPrefix,
        SelfImport,

        // Sema
        InvalidLeftHandSideAssignment,
        InvalidBinaryExpressionType: struct {
            left: SemaType,
            operator: tokens.TokenKind,
            right: SemaType,
        },
        ImpossibleComparison: struct {
            left: SemaType,
            operator: tokens.TokenKind,
            right: SemaType,
        },
        IdentifierAlreadyExist: struct {
            identifier: []const u8,
        },
        TypeMismatch: struct {
            expected: SemaType,
            found: SemaType,
        },
        ReturnTypeMismatch: struct {
            expected: SemaType,
            found: SemaType,
        },
        UndefinedIdentifier: struct { identifier: []const u8 },
        UndefinedBuiltin: struct { identifier: []const u8 },
        UndefinedType: struct { identifier: []const u8 },
        FinalIdentifierAssignment: struct { identifier: []const u8 },
        ConstIdentifierAssignment: struct { identifier: []const u8 },
        ConstIdentifierMutation: struct { identifier: []const u8 },
        FunctionAssignment: struct { identifier: []const u8 },
        StructAssignment: struct { identifier: []const u8 },
        VoidValueStorage: struct { identifier: []const u8 },
        MissingReturn: struct { name: []const u8 },
        IntegerOverflow,
        IllegalReturn,
        IllegalTopLevelStatement,
        IllegalBreak,
        IllegalContinue,
        NestedFunctionDeclaration,
        NonCallableCallee: struct { callee_type: SemaType },
        TooFewArguments: struct { expected: usize, found: usize },
        TooManyArguments: struct { expected: usize, found: usize },
        NonVoidMainReturnType: struct { found: SemaType },
        ArraySizeNotConstant,
        InvalidArraySize: struct { value: i128 },
        ArraySizeMismatch: struct { expected: u64, found: u64 },
        ArraySizeTooLarge: struct { found: i128, max: u64 },
        CannotInferLiteralType,
        InvalidIndexOperand: struct { found_type: SemaType },
        InvalidIndexType: struct { found: SemaType, left: Indexable },
        NamedFieldsRequireStruct: struct { found: SemaType },
        DuplicateField: struct { name: []const u8 },
        DuplicateFieldInit: struct { name: []const u8 },
        UnknownField: struct { name: []const u8, struct_name: []const u8 },
        MissingField: struct { name: []const u8, struct_name: []const u8 },
        InvalidVoidType: struct { context: []const u8 },
        InvalidNullableType: struct { inner: SemaType },
        RecursiveStruct: struct { name: []const u8 },
        NonStructAccess: struct { sem_type: SemaType },
        NullUnwrapOfNull,
        UnknownModuleMember: struct { module: []const u8, name: []const u8 },
        NamespaceAsValue: struct { name: []const u8 },
        OrElseNotNullable: struct { found: SemaType },
        NotAModule: struct { name: []const u8 },
        BlockExprNeverPropagate,
        DuplicateBlockLabel: struct { name: []const u8 },
        UndefinedBlockLabel: struct { name: []const u8 },
        GlobalCycle: struct { name: []const u8 },
        BlockExprFallsThrough,
        IllegalPropagation,
        NoMainEntryPoint,
        NestedVisibility,
        VisibilityOnNonDeclaration,
        VisibilityOutsideTopLevel,
        PrivateModuleMember: struct { module: []const u8, name: []const u8 },
        ForRangeTakesOneVariable,
        NotIterable: struct { sem_type: SemaType },
        DuplicateGeneric: struct { name: []const u8 },
        GenericShadowsBuiltin: struct { name: []const u8 },
        GenericRequiresTypeArgs: struct { name: []const u8 },
        GenericArgCountMismatch: struct { name: []const u8, expected: usize, found: usize },
        EmptyGenericParameters,
        EmptyTypeArguments,
        NotGeneric: struct { kind: ?SemaType },
        InvalidZeroInitType: struct { kind: SemaType },
        IllegalInnerStatement: struct { kind: []const u8 },
        InvalidImplTarget: struct { found: SemaType },
        DuplicateMethod: struct { type_name: []const u8, name: []const u8 },
        MethodShadowsField: struct { struct_name: []const u8, name: []const u8 },
        ImplGenericsUnsupported,
        UnknownMethod: struct { sem_type: SemaType, name: []const u8 },
        StaticMethodOnValue: struct { name: []const u8 },
        ImplTargetIsTypeParameter: struct { name: []const u8 },
        UnusedImplTypeParameter: struct { name: []const u8 },
        FixedArrayImplTarget,
        AmbiguousMethod: struct { sem_type: SemaType, name: []const u8 },
        BoundMethodAsValue,

        pub fn toMessage(self: Kind, writer: *std.Io.Writer) !void {
            switch (self) {
                .ParseIntegerOverflow => try writer.writeAll("integer literal overflowed while parsing"),
                .MissingRightHandSideExpression => try writer.writeAll("expected an expression after the operator"),
                .InvalidLeftHandSideDeclaration => try writer.writeAll("invalid expression on the left-hand side of a declaration"),
                .MissingType => try writer.writeAll("expected a type in this declaration"),
                .ExpectedToken => |e| try writer.print("expected \"{s}\" found \"{s}\"", .{ @tagName(e.expected), @tagName(e.found) }),
                .UnexpectedTokenInType => |u| try writer.print("unexpected token \"{s}\" in type expression", .{@tagName(u.found)}),
                .UnexpectedToken => |u| try writer.print("unexpected token \"{s}\"", .{@tagName(u.found)}),
                .RedundantConst => try writer.print("redundant const modifier", .{}),
                .RedundantFinal => try writer.print("redundant final modifier", .{}),
                .ArraySizeTypeInfer => try writer.print("cannot infer array size at type level", .{}),
                .IllegalArraySizeExpression => try writer.print("cannot use expression for array indexing", .{}),
                .InvalidBuiltinCallee => try writer.writeAll("expected an identifier before \"#\" in a builtin call"),
                .ExpectedTypeArgument => try writer.writeAll("expected at least one type argument"),
                .EmptyTypeParameters => try writer.writeAll("expected at least one type parameter"),
                .SelfTakesNoType => try writer.writeAll("\"self\" cannot have a type annotation, its type is the type being implemented"),

                .ModuleNameMismatch => |m| try writer.print("module name \"{s}\" and filename \"{s}\" do not match", .{ m.found, m.file_name }),
                .ModuleNotFound => |m| try writer.print("cannot find module \"{s}\"", .{m.name}),
                .ImportCycle => |m| try writer.print("importing \"{s}\" creates a cycle", .{m.name}),
                .RedundantRootPrefix => try writer.writeAll("redundant \"@/\" prefix"),
                .SelfImport => try writer.writeAll("a module cannot import itself"),

                .InvalidBinaryExpressionType => |e| try writer.print("operator '{s}' cannot be applied to type \"{f}\" and \"{f}\"", .{ @tagName(e.operator), e.left, e.right }),
                .IdentifierAlreadyExist => |e| try writer.print("cannot redeclare identifier \"{s}\"", .{e.identifier}),
                .TypeMismatch => |e| switch (e.expected) {
                    .nullable => |inner| {
                        if (e.found == .nullable) {
                            try writer.print("expected type \"{f}\", found type \"{f}\" instead", .{ e.expected, e.found });
                        } else {
                            try writer.print("expected \"{f}\", \"{f}\" or null, found type \"{f}\" instead", .{ inner.*, e.expected, e.found });
                        }
                    },
                    // this any prong only emits if found is void
                    .any => try writer.print("expected a non-void type", .{}),
                    else => try writer.print("expected type \"{f}\", found type \"{f}\" instead", .{ e.expected, e.found }),
                },
                .ReturnTypeMismatch => |e| switch (e.expected) {
                    .nullable => |inner| {
                        if (e.found == .nullable) {
                            try writer.print("expected return type \"{f}\", found type \"{f}\" instead", .{ e.expected, e.found });
                        } else {
                            try writer.print("expected \"{f}\", \"{f}\" or null, found return type \"{f}\" instead", .{ inner.*, e.expected, e.found });
                        }
                    },
                    // this any prong only emits if found is void
                    .any => try writer.print("expected a non-void return type", .{}),
                    else => try writer.print("expected return type \"{f}\", found type \"{f}\" instead", .{ e.expected, e.found }),
                },
                .UndefinedBuiltin => |n| try writer.print("cannot resolve builtin \"{s}\"", .{n.identifier}),
                .ImpossibleComparison => |e| try writer.print("cannot perform comparison \"{s}\" to type \"{f}\" and \"{f}\"", .{ @tagName(e.operator), e.left, e.right }),
                .InvalidLeftHandSideAssignment => try writer.print("cannot assign to this expression", .{}),
                .UndefinedIdentifier => |i| try writer.print("cannot resolve identifier \"{s}\"", .{i.identifier}),
                .UndefinedType => |i| try writer.print("cannot resolve type \"{s}\"", .{i.identifier}),
                .FinalIdentifierAssignment => |f| try writer.print("cannot assign to final identifier \"{s}\"", .{f.identifier}),
                .ConstIdentifierAssignment => |f| try writer.print("cannot assign to constant identifier \"{s}\"", .{f.identifier}),
                .ConstIdentifierMutation => |f| try writer.print("cannot mutate constant identifier \"{s}\"", .{f.identifier}),
                .FunctionAssignment => |f| try writer.print("cannot assign to a function \"{s}\"", .{f.identifier}),
                .StructAssignment => |f| try writer.print("cannot assign to a struct \"{s}\"", .{f.identifier}),
                .VoidValueStorage => |v| try writer.print("cannot store a value of type \"void\" to \"{s}\"", .{v.identifier}),
                .IllegalReturn => try writer.print("cannot return from outside a function", .{}),
                .IntegerOverflow => try writer.print("integer value overflowed", .{}),
                .MissingReturn => |r| try writer.print("missing return in function \"{s}\"", .{r.name}),
                .IllegalTopLevelStatement => try writer.print("statement not allowed at top level", .{}),
                .NestedFunctionDeclaration => try writer.print("function declaration not allowed inside a function", .{}),
                .NonCallableCallee => |n| try writer.print("cannot call value of type \"{f}\"", .{n.callee_type}),
                .TooManyArguments => |t| try writer.print("too many arguments. expected {d} but got {d} instead", .{ t.expected, t.found }),
                .TooFewArguments => |t| try writer.print("too few arguments. expected {d} but got {d} instead", .{ t.expected, t.found }),
                .IllegalBreak => try writer.print("cannot break outside a loop", .{}),
                .IllegalContinue => try writer.print("cannot continue outside a loop", .{}),
                .NonVoidMainReturnType => |f| try writer.print("\"main\" function must return a \"void\" type. found {f}", .{f.found}),
                .ArraySizeNotConstant => try writer.writeAll("array size must be a compile-time constant"),
                .InvalidArraySize => |a| try writer.print("invalid array size {d}", .{a.value}),
                .ArraySizeMismatch => |a| try writer.print("expected at most {d} elements but got {d} instead", .{ a.expected, a.found }),
                .ArraySizeTooLarge => |a| try writer.print("compile-time array size {d} exceeds the maximum encodable value of {d}", .{ a.found, a.max }),
                .CannotInferLiteralType => try writer.print("cannot infer the type of this literal, it needs a type for context", .{}),
                .InvalidIndexOperand => |f| try writer.print("cannot index value of type \"{f}\"", .{f.found_type}),
                .InvalidIndexType => |f| try writer.print("invalid index type \"{f}\" to a {s}", .{ f.found, fmtIndexLeft(f.left) }),
                .NamedFieldsRequireStruct => |n| try writer.print("named fields can only initialize a struct, found type \"{f}\"", .{n.found}),
                .DuplicateField => |d| try writer.print("duplicate field \"{s}\"", .{d.name}),
                .DuplicateFieldInit => |d| try writer.print("field \"{s}\" is initialized more than once", .{d.name}),
                .UnknownField => |u| try writer.print("struct \"{s}\" has no field \"{s}\"", .{ u.struct_name, u.name }),
                .MissingField => |m| try writer.print("missing field \"{s}\" in initializer of struct \"{s}\"", .{ m.name, m.struct_name }),
                .InvalidVoidType => |v| try writer.print("\"void\" cannot be used as {s}", .{v.context}),
                .InvalidNullableType => |t| try writer.print("cannot make type \"{f}\" nullable", .{t.inner}),
                .RecursiveStruct => |r| try writer.print("struct \"{s}\" contains itself and can never be constructed", .{r.name}),
                .NonStructAccess => |n| try writer.print("cannot access members: expected a struct, found \"{f}\"", .{n.sem_type}),
                .NullUnwrapOfNull => try writer.writeAll("unwrapping a \"null\" expression with \".?\" will always fail"),
                .UnknownModuleMember => |u| try writer.print("module \"{s}\" has no member \"{s}\"", .{ u.module, u.name }),
                .NamespaceAsValue => |n| try writer.print("module \"{s}\" cannot be used as a value", .{n.name}),
                .OrElseNotNullable => |o| try writer.print("left side of 'or_else' must be nullable, found '{f}'", .{o.found}),
                .NotAModule => |n| try writer.print("\"{s}\" is not an imported module", .{n.name}),
                .BlockExprNeverPropagate => try writer.writeAll("block expression never yields a value"),
                .DuplicateBlockLabel => |d| try writer.print("block label \"{s}\" is already in use by an enclosing block", .{d.name}),
                .UndefinedBlockLabel => |u| try writer.print("cannot resolve block label \"{s}\"", .{u.name}),
                .BlockExprFallsThrough => try writer.writeAll("block expression can reach its end without yielding a value"),
                .IllegalPropagation => try writer.writeAll("cannot propagate a value outside a block expression"),
                .NoMainEntryPoint => try writer.writeAll("module \"main\" must have a main function"),
                .GlobalCycle => |g| try writer.print("global \"{s}\" depends on its own value", .{g.name}),
                .NestedVisibility => try writer.writeAll("\"pub:\" cannot be nested inside another \"pub:\""),
                .VisibilityOnNonDeclaration => try writer.writeAll("only top level declarations can be made public"),
                .VisibilityOutsideTopLevel => try writer.writeAll("\"pub:\" is only allowed at the top level"),
                .PrivateModuleMember => |p| try writer.print("\"{s}\" is a private member of module \"{s}\"", .{ p.name, p.module }),
                .ForRangeTakesOneVariable => try writer.writeAll("a range loop takes a single loop variable"),
                .NotIterable => |n| try writer.print("cannot iterate over value of type \"{f}\"", .{n.sem_type}),
                .DuplicateGeneric => |d| try writer.print("duplicate generic parameter \"{s}\"", .{d.name}),
                .GenericShadowsBuiltin => |n| try writer.print("generic declaration shadows builtin type \"{s}\"", .{n.name}),
                .GenericRequiresTypeArgs => |d| try writer.print("generic \"{s}\" requires type arguments", .{d.name}),
                .GenericArgCountMismatch => |d| {
                    const noun = if (d.expected == 1) "type argument" else "type arguments";
                    if (d.found < d.expected) {
                        try writer.print("\"{s}\" needs {d} {s} but got {d}", .{ d.name, d.expected, noun, d.found });
                    } else {
                        try writer.print("\"{s}\" takes {d} {s} but got {d}", .{ d.name, d.expected, noun, d.found });
                    }
                },
                .EmptyGenericParameters => try writer.writeAll("expected at least one generic parameter, found empty brackets"),
                .EmptyTypeArguments => try writer.writeAll("expected at least one type argument, found empty brackets"),
                .NotGeneric => |n| if (n.kind) |t| try writer.print("\"{f}\" type takes no type arguments", .{t}) else try writer.writeAll("this expression takes no type argument"),
                .InvalidZeroInitType => |t| try writer.print("cannot zero-initialize array elements of type \"{f}\"", .{t.kind}),
                .IllegalInnerStatement => |i| try writer.print("\"{s}\" statements must be top-level", .{i.kind}),
                .InvalidImplTarget => |t| try writer.print("cannot implement methods on type \"{f}\"", .{t.found}),
                .DuplicateMethod => |d| try writer.print("type \"{s}\" already has a method \"{s}\"", .{ d.type_name, d.name }),
                .MethodShadowsField => |m| try writer.print("struct \"{s}\" already has a field \"{s}\"", .{ m.struct_name, m.name }),
                .ImplGenericsUnsupported => try writer.writeAll("generic methods are not supported yet"),
                .UnknownMethod => |u| try writer.print("type \"{f}\" has no method \"{s}\"", .{ u.sem_type, u.name }),
                .StaticMethodOnValue => |s| try writer.print("\"{s}\" is a static method and cannot be called on a value", .{s.name}),
                .ImplTargetIsTypeParameter => |t| try writer.print("impl target cannot be the type parameter \"{s}\", that would add these methods to every type", .{t.name}),
                .UnusedImplTypeParameter => |t| try writer.print("type parameter \"{s}\" does not appear in the impl target, so it can never be inferred", .{t.name}),
                .FixedArrayImplTarget => try writer.writeAll("fixed-size arrays cannot be impl targets, use a dynamic array"),
                .AmbiguousMethod => |a| try writer.print("more than one impl provides method \"{s}\" for type \"{f}\"", .{ a.name, a.sem_type }),
                .BoundMethodAsValue => try writer.writeAll("a method can only be called right now, binding it to a value is not supported yet"),
            }
        }
    };

    pub const Annotation = union(enum) {
        note: Note,
        help: Help,
    };

    pub const Note = struct {
        span: ?tokens.Span = null,
        message: []const u8,
        file: ?SourceFile = null,
    };

    pub const Help = struct {
        message: []const u8,
    };
};

fn fmtIndexLeft(idx: IglotDiagnostic.Indexable) []const u8 {
    return switch (idx) {
        .string => "string",
        .dynamic_array => "dynamic array",
        .fixed_array => "fixed array",
    };
}
