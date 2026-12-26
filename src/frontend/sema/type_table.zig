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
const Span = @import("../lexer/tokens.zig").Span;
const ast = @import("../parser/ast.zig");
const IglotSemanticAnalyzer = @import("sema.zig").IglotSemanticAnalyzer;

pub const builtin_type_map: std.StaticStringMap(SemaType) = .initComptime(.{
    .{ "string", .string },
    .{ "char", .char },
    .{ "int", .int },
    .{ "wideint", .wideint },
    .{ "float", .float },
    .{ "double", .double },
    .{ "bool", .bool },
    .{ "void", .void },
    .{ "char", .char },
});

pub const SemaArraySize = union(enum) {
    infer,
    dynamic,
    unknown, // const-eval failed, error already reported
    known: u64,
    unbounded, // used by builtin functions

    pub fn compatible(a: SemaArraySize, b: SemaArraySize) bool {
        return switch (a) {
            .known => |x| switch (b) {
                .known => |y| x == y,
                else => true,
            },
            else => true,
        };
    }
};

pub const SemaType = union(enum) {
    string,
    char,
    int, // i64
    wideint, // i128
    float,
    bool,
    double,
    void,
    noreturn,

    function: Function,
    @"struct": *Struct,
    array: Array,
    constant: *SemaType,
    nullable: *SemaType,
    null,

    /// a generic fn template. only holds the decl: nothing in the signature is
    /// resolved until an instantiation binds each generic to a real type.
    generic_function: GenericFunction,

    // builtin params only, for now. used in args
    any,

    // poison type for error recovery so `eql`
    // and `accepts` wont report again.
    err,

    // special type used for error messages
    number,

    pub const Function = struct {
        parameters: []*SemaType,
        return_type: *SemaType,
    };

    pub const GenericFunction = struct {
        module_id: u32,
        decl: *const ast.FunctionDeclarationStatement,
    };

    pub const Array = struct {
        size: SemaArraySize,
        element_type: *SemaType,
    };

    pub const Struct = struct {
        name: []const u8,
        module_id: u32 = std.math.maxInt(u32), // builtins keep the default
        fields: []Field,
        name_index_map: std.StringHashMap(u32),

        pub const Field = struct {
            name: []const u8,
            sema_type: *SemaType,
            mutability: ast.TypeExpression.Mutability,
            span: Span,
        };
    };

    /// strict: rejects array infer anywhere.
    pub fn fromTypeExpression(
        sema: *IglotSemanticAnalyzer,
        allocator: std.mem.Allocator,
        type_expr: ast.TypeExpression,
    ) !?SemaType {
        const t = try resolve(sema, allocator, type_expr) orelse return null;

        if (t.hasInfer()) {
            try sema.reportError(allocator, .{
                .span = type_expr.span,
                .kind = .ArraySizeTypeInfer,
            });
            return null;
        }

        return t;
    }

    /// only for array literal heads, where the outermost `_` is legal.
    pub fn fromTypeExpressionAllowInfer(
        sema: *IglotSemanticAnalyzer,
        allocator: std.mem.Allocator,
        type_expr: ast.TypeExpression,
    ) !?SemaType {
        return resolve(sema, allocator, type_expr);
    }

    /// true if any array size in this type is inferred
    pub fn hasInfer(self: SemaType) bool {
        return switch (self) {
            .array => |a| a.size == .infer or a.element_type.hasInfer(),
            .function => |f| blk: {
                for (f.parameters) |p| {
                    if (p.hasInfer()) break :blk true;
                }
                break :blk f.return_type.hasInfer();
            },
            else => false,
        };
    }

    /// the actual recursion. all nested calls go through `resolve`, never
    /// the strict wrapper, so `[_][2]int` survives until validateArrayExpr.
    fn resolve(
        sema: *IglotSemanticAnalyzer,
        allocator: std.mem.Allocator,
        type_expr: ast.TypeExpression,
    ) anyerror!?SemaType {
        return switch (type_expr.kind) {
            .identifier => |i| blk: {
                if (builtin_type_map.get(i)) |t| break :blk t;
                if (sema.type_table.lookupType(i)) |e| {
                    break :blk e.sem_type;
                }

                try sema.reportError(allocator, .{
                    .span = type_expr.span,
                    .kind = .{ .UndefinedType = .{ .identifier = i } },
                });
                break :blk null;
            },
            .final => |f| try resolve(sema, allocator, f.*),
            .function => |f| blk: {
                var params: std.ArrayList(*SemaType) = .empty;

                for (f.parameters) |te| {
                    const typ = try resolve(sema, allocator, te.*) orelse return null;
                    const typ_ptr = try allocator.create(SemaType);
                    typ_ptr.* = typ;

                    try params.append(allocator, typ_ptr);
                }

                const ret_sema = try resolve(sema, allocator, f.return_type.*) orelse return null;
                const ret_ptr = try allocator.create(SemaType);
                ret_ptr.* = ret_sema;

                break :blk .{
                    .function = .{
                        .parameters = try params.toOwnedSlice(allocator),
                        .return_type = ret_ptr,
                    },
                };
            },
            .array => |a| blk: {
                const size: SemaArraySize = switch (a.size) {
                    .infer => .infer,
                    .dynamic => .dynamic,
                    .expr => |e| try sema.resolveArraySize(allocator, e, type_expr.span),
                };

                const elem = try resolve(sema, allocator, a.element_type.*) orelse return null;
                if (try elem.rejectInvalidStorage(sema, allocator, a.element_type.span, "an array element type")) return null;

                const elem_ptr = try allocator.create(SemaType);
                elem_ptr.* = elem;

                break :blk .{ .array = .{ .size = size, .element_type = elem_ptr } };
            },
            .constant => |c| try resolve(sema, allocator, c.*),
            .nullable => |inner| blk: {
                const t = try fromTypeExpression(sema, allocator, inner.*) orelse return null;

                if (t == .nullable) {
                    try sema.reportError(allocator, .{
                        .span = type_expr.span,
                        .kind = .{ .InvalidNullableType = .{ .inner = t } },
                    });
                    return null;
                }

                const p = try allocator.create(SemaType);
                p.* = t;
                break :blk .{ .nullable = p };
            },
            .member => |*m| blk: {
                const ma = try sema.resolveModuleType(allocator, m, m.object.span);
                switch (ma) {
                    .failed => return null,
                    .not_module => {
                        const name = switch (m.object.kind) {
                            .identifier => |i| i,
                            else => "<expression>", // should be uunreachable but just in case
                        };
                        try sema.reportError(allocator, .{
                            .span = m.object.span,
                            .kind = .{ .NotAModule = .{ .name = name } },
                        });
                        return null;
                    },
                    .ok => |t| break :blk t,
                }
            },
        };
    }

    pub fn rejectInvalidStorage(
        self: SemaType,
        sema: *IglotSemanticAnalyzer,
        allocator: std.mem.Allocator,
        span: Span,
        context: []const u8,
    ) !bool {
        if (self != .void and self != .noreturn) return false;

        try sema.reportError(allocator, .{
            .span = span,
            .kind = .{ .InvalidVoidType = .{ .context = context } },
        });
        return true;
    }

    pub fn format(self: SemaType, writer: *std.Io.Writer) !void {
        try writeSymbolString(writer, self);
    }

    pub fn writeSymbolString(writer: *std.Io.Writer, symbol: SemaType) !void {
        try switch (symbol) {
            .string => writer.print("string", .{}),
            .char => writer.print("char", .{}),
            .int => writer.print("int", .{}),
            .wideint => writer.print("wideint", .{}),
            .float => writer.print("float", .{}),
            .double => writer.print("double", .{}),
            .bool => writer.print("bool", .{}),
            .number => writer.print("number", .{}),
            .void => writer.print("void", .{}),
            .nullable => |n| writer.print("?{f}", .{n.*}),
            .null => try writer.writeAll("null"),
            .function => |f| {
                try writer.writeAll("fn (");

                for (f.parameters, 0..) |p, i| {
                    try writeSymbolString(writer, p.*);

                    if (f.parameters.len != i + 1)
                        try writer.writeAll(", ");
                }

                try writer.writeAll(") ");
                try writeSymbolString(writer, f.return_type.*);
            },
            .array => |a| {
                try writer.writeAll("[");
                switch (a.size) {
                    .infer, .unknown => try writer.writeAll("_"),
                    .dynamic => try writer.writeAll("dyn"),
                    .known => |n| try writer.print("{d}", .{n}),
                    .unbounded => try writer.writeAll("unbounded"),
                }
                try writer.writeAll("]");
                try writeSymbolString(writer, a.element_type.*);
            },
            .constant => |c| {
                try writer.writeAll("const ");
                try writeSymbolString(writer, c.*);
            },
            .any => try writer.writeAll("any"),
            .noreturn => try writer.writeAll("noreturn"),
            .@"struct" => |s| try writer.writeAll(s.name),
            // prints `add[T, U]`, straight from the decl, so no second formatter
            .generic_function => |g| {
                try writer.print("{s}[", .{g.decl.identifier.value});
                for (g.decl.generics, 0..) |gen, i| {
                    if (i != 0) try writer.writeAll(", ");
                    try writer.writeAll(gen.value);
                }
                try writer.writeAll("]");
            },
            .err => unreachable,
        };
    }

    pub fn eql(self: SemaType, other: SemaType) bool {
        if (self == .err or other == .err) return true;
        if (std.meta.activeTag(self) != std.meta.activeTag(other)) return false;

        return switch (self) {
            .constant => |c| c.eql(other.constant.*),
            .function => |sf| blk: {
                const of = other.function;

                if (sf.parameters.len != of.parameters.len) break :blk false;

                for (sf.parameters, of.parameters) |sp, op| {
                    if (!sp.eql(op.*)) break :blk false;
                }

                break :blk sf.return_type.eql(of.return_type.*);
            },

            .array => |sa| blk: {
                const oa = other.array;
                if (!sa.element_type.eql(oa.element_type.*)) break :blk false;
                break :blk sa.size.compatible(oa.size);
            },

            .@"struct" => |s| s.module_id == other.@"struct".module_id and std.mem.eql(u8, s.name, other.@"struct".name),
            .nullable => |n| n.eql(other.nullable.*),
            // two templates are the same only if they are the same decl
            .generic_function => |g| g.decl == other.generic_function.decl,
            else => true,
        };
    }

    /// Checks whether `found` satisfies the constraints of `self`:
    /// `expected.accepts(found)`.
    /// `any` accepts any non-void type, including array elements of differing types.
    /// Unbounded arrays accept any length while still validating their element types.
    pub fn accepts(self: SemaType, found: SemaType) bool {
        if (self == .err or found == .err) return true;

        return switch (self) {
            .any => return std.meta.activeTag(found) != .void,
            .array => |a| blk: {
                if (a.size == .unbounded) {
                    if (found != .array) break :blk false;
                    break :blk a.element_type.accepts(found.array.element_type.*);
                }

                break :blk found.eql(self);
            },
            .nullable => |inner| switch (found) {
                .null => true,
                .nullable => |f| inner.accepts(f.*),
                else => inner.accepts(found),
            },
            else => found.eql(self),
        };
    }

    pub fn is_numerical(self: SemaType) bool {
        return switch (self) {
            .int, .wideint, .float, .double => true,
            else => false,
        };
    }
};

pub const TypeEntry = struct {
    sem_type: SemaType,
    span: Span,
    mutability: ast.TypeExpression.Mutability,
    is_builtin: bool = false,
    is_public: bool = false,

    /// initializer expression for this symbol. only populated for constant
    /// declarations, since those are the only ones with a compile-time value
    /// evalConstInt can resolve. null for everything else (mutable, final, params, etc).
    init_expr: ?*const ast.Expression = null,
};

/// scoped symbol storage with two separate namespaces per scope:
/// values (variables, params, functions) and types (struct decls).
/// types only appear in type position, so a value can never be used as
/// a type: `bar :: foo = {}` errors when `foo` is a variable.
///
/// generics bind into the types namespace: instantiating `add[int]` declares
/// `T` as a type entry whose sem_type is `int`, and `resolve` finds it through
/// lookupType like any struct name.
pub const TypeTable = struct {
    scopes: std.ArrayList(Scope),

    const SymbolTable = std.StringHashMapUnmanaged(*TypeEntry);

    const Scope = struct {
        values: SymbolTable = .empty,
        types: SymbolTable = .empty,

        fn deinit(self: *Scope, allocator: std.mem.Allocator) void {
            self.values.deinit(allocator);
            self.types.deinit(allocator);
        }
    };

    pub const Hidden = []Scope;
    const Self = @This();

    pub fn init(allocator: std.mem.Allocator) !Self {
        var self = Self{ .scopes = .empty };
        try self.enterScope(allocator);
        return self;
    }

    pub fn deinit(self: *Self, allocator: std.mem.Allocator) void {
        for (self.scopes.items) |*scope| scope.deinit(allocator);
        self.scopes.deinit(allocator);
    }

    pub fn enterScope(self: *Self, allocator: std.mem.Allocator) !void {
        try self.scopes.append(allocator, .{});
    }

    pub fn leaveScope(self: *Self, allocator: std.mem.Allocator) void {
        var scope = self.scopes.pop() orelse unreachable;
        scope.deinit(allocator);
    }

    /// takes every scope above the global one (index 0) off the stack, so a
    /// generic fn body checked during instantiation can't see the caller's
    /// locals. pair with restoreHidden using the same allocator, and do
    /// enterScope/leaveScope strictly between the two calls.
    /// assumes the template was declared in the global scope. templates from
    /// imported modules would need their own module's scope instead.
    pub fn hideToGlobal(self: *Self, allocator: std.mem.Allocator) !Hidden {
        const saved = try allocator.dupe(Scope, self.scopes.items[1..]);
        self.scopes.shrinkRetainingCapacity(1);
        return saved;
    }

    /// can't fail: hideToGlobal kept the capacity and anything pushed since was popped
    pub fn restoreHidden(self: *Self, allocator: std.mem.Allocator, saved: Hidden) void {
        self.scopes.appendSliceAssumeCapacity(saved);
        allocator.free(saved);
    }

    fn current(self: *Self) *Scope {
        return &self.scopes.items[self.scopes.items.len - 1];
    }

    /// values: variables, params, functions.
    pub fn declareIdentifier(self: *Self, allocator: std.mem.Allocator, identifier: []const u8, entry: TypeEntry) !void {
        const e = try allocator.create(TypeEntry);
        e.* = entry;
        try self.current().values.put(allocator, identifier, e);
    }

    pub fn lookupCurrentScope(self: *Self, identifier: []const u8) ?*TypeEntry {
        return self.current().values.get(identifier);
    }

    pub fn lookupIdentifier(self: *Self, identifier: []const u8) ?*TypeEntry {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].values.get(identifier)) |entry| return entry;
        }
        return null;
    }

    /// types: struct declarations and bound generics. resolved by type
    /// expressions only, so they never see variables.
    pub fn declareType(self: *Self, allocator: std.mem.Allocator, identifier: []const u8, entry: TypeEntry) !void {
        const e = try allocator.create(TypeEntry);
        e.* = entry;
        try self.current().types.put(allocator, identifier, e);
    }

    pub fn lookupTypeCurrentScope(self: *Self, identifier: []const u8) ?*TypeEntry {
        return self.current().types.get(identifier);
    }

    pub fn lookupType(self: *Self, identifier: []const u8) ?*TypeEntry {
        var i = self.scopes.items.len;
        while (i > 0) {
            i -= 1;
            if (self.scopes.items[i].types.get(identifier)) |entry| return entry;
        }
        return null;
    }
};
