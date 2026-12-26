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
const ast = @import("../ast.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseStatement = @import("parseStatement.zig").parseStatement;
const parseExpression = @import("parseExpression.zig").parseExpression;
const Precedence = @import("../precedence.zig").Precedence;
const parseScopedStatement = @import("block_statement.zig").parseScopedStatement;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseWhileStatement(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const while_kw = parser.cur_tok;

    parser.nextToken();
    const cond = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;
    if (!try parser.expectPeek(allocator, .colon)) return null;

    const body = try allocator.create(ast.Statement);

    if (parser.peekTokenIs(.left_brace)) {
        const stmts = try parseScopedStatement(parser, allocator) orelse return null;
        body.* = .{ .span = stmts.span, .kind = .{ .scoped = stmts } };
    } else {
        body.* = try parseStatement(parser, allocator) orelse return null;
    }

    const span: Span = .mergeFromSpans(while_kw.span, parser.cur_tok.span);
    return .{
        .span = span,
        .kind = .{
            .while_stmt = .{
                .condition = cond,
                .body = body,
                .span = span,
            },
        },
    };
}
