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
const tokens = @import("../lexer/tokens.zig");
const typed_ast = @import("typed_ast.zig");

pub fn stmtNever(stmt: *const typed_ast.TypedStmt) bool {
    switch (stmt.*) {
        .expression => |e| return exprNever(e.typed),
        .variable_declaration => |v| return exprNever(v.value),
        .block => |b| return listNever(b.typed_stmts),
        .scoped => |s| return listNever(s.typed_stmts),
        .if_stmt => |f| {
            if (exprNever(f.condition)) return true;
            const alt = f.alternative orelse return false;
            if (!stmtNever(f.consequence)) return false;
            return stmtNever(alt);
        },

        .loop => |l| return !loopCanBreak(&l.body),
        .while_stmt => |w| {
            if (exprNever(w.condition)) return true;
            if (!isLiteralTrue(w.condition)) return false;
            return !stmtCanBreak(w.body);
        },
        .for_stmt => |f| {
            if (f.iterable == .range) return false;
            if (exprNever(f.iterable.collection.value)) return true;
            return !stmtCanBreak(f.body);
        },
        .struct_decl, .function_decl => return false,
    }
}

pub fn listNever(stmts: []const typed_ast.TypedStmt) bool {
    for (stmts) |*s| {
        if (stmtNever(s)) return true;
    }
    return false;
}

pub fn exprNever(e: *const typed_ast.TypedExpr) bool {
    switch (e.kind) {
        .return_expr,
        .break_expr,
        .continue_expr,
        .prop_expr,
        => return true,

        .identifier,
        .double,
        .integer,
        .wide_integer,
        .float,
        .string,
        .module_ref,
        .char,
        => return false,

        .block_expr => |b| return !b.yields,

        .member => |m| return exprNever(m.object),
        .bound_method => |m| return exprNever(m.receiver),
        .builtin_member => |m| return exprNever(m.object),
        .null_unwrap => |n| return exprNever(n.left),
        .unary => |u| return exprNever(u.rhs),
        .index => |i| {
            if (exprNever(i.left)) return true;
            return exprNever(i.index);
        },
        .assignment => |a| {
            if (exprNever(a.assignee)) return true;
            return exprNever(a.value);
        },
        .binary => |b| {
            if (exprNever(b.left)) return true;
            if (rhsIsConditional(b.operator)) return false;
            return exprNever(b.right);
        },
        .array => |a| return anyNever(a.elements),
        .struct_init => |s| return anyNever(s.fields),
        .call => |c| {
            if (exprNever(c.callee)) return true;
            return anyNever(c.arguments);
        },
    }
}

fn anyNever(list: anytype) bool {
    for (list) |e| {
        if (exprNever(e)) return true;
    }
    return false;
}

fn rhsIsConditional(op: tokens.TokenKind) bool {
    switch (op) {
        .or_else, .@"and", .@"or" => return true,
        else => return false,
    }
}

pub fn loopCanBreak(body: *const typed_ast.TypedScopedStatement) bool {
    return listCanBreak(body.typed_stmts);
}

fn listCanBreak(stmts: []const typed_ast.TypedStmt) bool {
    for (stmts) |*s| {
        if (stmtCanBreak(s)) return true;
    }
    return false;
}

pub fn stmtCanBreak(stmt: *const typed_ast.TypedStmt) bool {
    switch (stmt.*) {
        .expression => |e| return exprCanBreak(e.typed),
        .variable_declaration => |v| return exprCanBreak(v.value),
        .block => |b| return listCanBreak(b.typed_stmts),
        .scoped => |s| return listCanBreak(s.typed_stmts),
        .if_stmt => |f| {
            if (exprCanBreak(f.condition)) return true;
            if (stmtCanBreak(f.consequence)) return true;
            const alt = f.alternative orelse return false;
            return stmtCanBreak(alt);
        },

        .loop => return false,
        .while_stmt => |w| return exprCanBreak(w.condition),
        .struct_decl, .function_decl => return false,
        .for_stmt => |f| {
            if (f.iterable == .range) return false;
            if (exprCanBreak(f.iterable.collection.value)) return true;
            return stmtCanBreak(f.body);
        },
    }
}

pub fn exprCanBreak(e: *const typed_ast.TypedExpr) bool {
    switch (e.kind) {
        .break_expr => return true,

        // return leaves the fn, it never targets a loop
        .return_expr,
        .continue_expr,
        .identifier,
        .integer,
        .wide_integer,
        .float,
        .string,
        .double,
        .module_ref,
        .char,
        => return false,

        .member => |m| return exprCanBreak(m.object),
        .bound_method => |m| return exprCanBreak(m.receiver),
        .builtin_member => |b| return exprCanBreak(b.object),
        .null_unwrap => |n| return exprCanBreak(n.left),
        .unary => |u| return exprCanBreak(u.rhs),
        .prop_expr => |p| return exprCanBreak(p.value),
        .index => |i| {
            if (exprCanBreak(i.left)) return true;
            return exprCanBreak(i.index);
        },
        .assignment => |a| {
            if (exprCanBreak(a.assignee)) return true;
            return exprCanBreak(a.value);
        },
        .binary => |b| {
            if (exprCanBreak(b.left)) return true;
            return exprCanBreak(b.right);
        },

        .block_expr => |b| return listCanBreak(b.body.typed_stmts),
        .array => |a| return anyCanBreak(a.elements),
        .struct_init => |s| return anyCanBreak(s.fields),
        .call => |c| {
            if (exprCanBreak(c.callee)) return true;
            return anyCanBreak(c.arguments);
        },
    }
}

fn anyCanBreak(list: anytype) bool {
    for (list) |e| {
        if (exprCanBreak(e)) return true;
    }
    return false;
}

fn isLiteralTrue(e: *const typed_ast.TypedExpr) bool {
    return switch (e.kind) {
        .identifier => |id| std.mem.eql(u8, id.value, "true"),
        else => false,
    };
}
