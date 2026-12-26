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

pub fn parseGenericInstExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    left: ast.Expression,
) !?ast.Expression {
    const left_ptr = try allocator.create(ast.Expression);
    left_ptr.* = left;

    const types = try parseTypes(parser, allocator) orelse return null;

    return .{
        .span = .mergeFromSpans(left.span, parser.cur_tok.span),
        .expr = .{ .generic_inst = .{ .callee = left_ptr, .type_args = types } },
    };
}

pub fn parseTypes(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?[]ast.TypeExpression {
    var types: std.ArrayList(ast.TypeExpression) = .empty;

    if (parser.peekTokenIs(.right_bracket)) {
        try parser.reportError(allocator, .{
            .span = parser.peek_tok.span,
            .kind = .ExpectedTypeArgument,
        });
        return null;
    }

    while (true) {
        parser.nextToken(); // cur = start of a type
        const t = try pt.parseType(parser, allocator, parser.cur_tok) orelse return null;
        try types.append(allocator, t);

        if (!parser.peekTokenIs(.comma)) break;
        parser.nextToken(); // cur = comma
        if (parser.peekTokenIs(.right_bracket)) break; // trailing comma
    }

    if (!try parser.expectPeek(allocator, .right_bracket)) return null;
    return try types.toOwnedSlice(allocator);
}
