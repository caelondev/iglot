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
const parseScopedStatement = @import("block_statement.zig").parseScopedStatement;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseVisibilityStatement(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const pub_kw = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .colon)) return null;

    const body = try allocator.create(ast.Statement);
    if (parser.peekTokenIs(.left_brace)) {
        const s = try parseScopedStatement(parser, allocator) orelse return null;
        body.* = .{
            .kind = .{ .scoped = s },
            .span = s.span,
        };
    } else {
        parser.nextToken();
        body.* = try parseStatement(parser, allocator) orelse return null;
    }

    const span = Span.mergeFromSpans(pub_kw.span, parser.cur_tok.span);
    return .{
        .span = span,
        .kind = .{
            .visibility_stmt = .{
                .body = body,
                .span = span,
            },
        },
    };
}
