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
const pt = @import("../type/parse_type_expression.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseExpression = @import("../statements/parseExpression.zig").parseExpression;
const ast = @import("../ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const Precedence = @import("../precedence.zig").Precedence;

pub fn parseCallExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    left: ast.Expression,
) !?ast.Expression {
    const left_ptr = try allocator.create(ast.Expression);
    left_ptr.* = left;
    const args = try parseArgs(parser, allocator) orelse return null;

    return .{
        .span = .mergeFromSpans(left.span, parser.cur_tok.span),
        .expr = .{
            .call = .{
                .callee = left_ptr,
                .callee_kind = .defined,
                .arguments = args,
            },
        },
    };
}

pub fn parseCallBuiltinExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    left: ast.Expression,
) !?ast.Expression {
    if (left.expr != .identifier) {
        try parser.reportError(allocator, .{ .span = left.span, .kind = .InvalidBuiltinCallee });
        return null;
    }
    if (!try parser.expectPeek(allocator, .left_parenthesis)) return null;

    const left_ptr = try allocator.create(ast.Expression);
    left_ptr.* = left;
    const args = try parseArgs(parser, allocator) orelse return null;

    return .{
        .span = .mergeFromSpans(left.span, parser.cur_tok.span),
        .expr = .{
            .call = .{
                .callee = left_ptr,
                .callee_kind = .builtin,
                .arguments = args,
            },
        },
    };
}

pub fn parseArgs(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?[]*ast.Expression {
    var args: std.ArrayList(*ast.Expression) = .empty;

    if (parser.peekTokenIs(.right_parenthesis)) {
        parser.nextToken();
        return try args.toOwnedSlice(allocator);
    }

    parser.nextToken();
    const first = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;
    const first_ptr = try allocator.create(ast.Expression);
    first_ptr.* = first;

    try args.append(allocator, first_ptr);

    while (parser.peekTokenIs(.comma)) {
        parser.nextToken();
        parser.nextToken();

        const arg = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;
        const arg_ptr = try allocator.create(ast.Expression);
        arg_ptr.* = arg;
        try args.append(allocator, arg_ptr);
    }

    if (!try parser.expectPeek(allocator, .right_parenthesis)) return null;
    return try args.toOwnedSlice(allocator);
}
