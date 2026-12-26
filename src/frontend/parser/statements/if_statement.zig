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
const parseExpression = @import("parseExpression.zig").parseExpression;
const parseStatement = @import("parseStatement.zig").parseStatement;
const parseScopedStatement = @import("block_statement.zig").parseScopedStatement;
const pt = @import("../type/parse_type_expression.zig");
const Precedence = @import("../precedence.zig").Precedence;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseIfStatement(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const keyword = parser.cur_tok;
    parser.nextToken();

    const cond = try parseExpression(
        parser,
        allocator,
        Precedence.lowest.toInt(),
    ) orelse {
        parser.skipMalformedBody();
        return null;
    };

    if (!try parser.expectPeek(allocator, .colon)) {
        parser.skipMalformedBody();
        return null;
    }

    var if_body: ast.Statement = undefined;

    if (parser.peekTokenIs(.left_brace)) {
        const stmt = try parseScopedStatement(parser, allocator) orelse return null;

        if_body = .{
            .span = stmt.span,
            .kind = .{
                .scoped = stmt,
            },
        };
    } else {
        parser.nextToken();
        if_body = try parseStatement(parser, allocator) orelse return null;
    }

    const cond_ptr = try allocator.create(ast.Expression);
    cond_ptr.* = cond;

    const consequence_ptr = try allocator.create(ast.Statement);
    consequence_ptr.* = if_body;

    if (!parser.peekTokenIs(.@"else")) {
        return .{
            .span = Span.mergeFromSpans(keyword.span, if_body.span),
            .kind = .{
                .if_stmt = .{
                    .condition = cond_ptr,
                    .consequence = consequence_ptr,
                    .alternative = null,
                },
            },
        };
    }

    parser.nextToken();

    var else_body: ast.Statement = undefined;

    if (parser.peekTokenIs(.@"if")) {
        parser.nextToken();
        else_body = try parseIfStatement(parser, allocator) orelse return null;
    } else {
        if (!try parser.expectPeek(allocator, .colon)) return null;

        if (parser.peekTokenIs(.left_brace)) {
            const stmt = try parseScopedStatement(parser, allocator) orelse return null;
            else_body = .{
                .span = stmt.span,
                .kind = .{ .scoped = stmt },
            };
        } else {
            parser.nextToken();
            else_body = try parseStatement(parser, allocator) orelse return null;
        }
    }

    const alternative_ptr = try allocator.create(ast.Statement);
    alternative_ptr.* = else_body;

    return .{
        .span = Span.mergeFromSpans(keyword.span, else_body.span),
        .kind = .{
            .if_stmt = .{
                .condition = cond_ptr,
                .consequence = consequence_ptr,
                .alternative = alternative_ptr,
            },
        },
    };
}
