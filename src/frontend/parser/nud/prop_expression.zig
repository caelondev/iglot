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
const parseExpression = @import("../statements/parseExpression.zig").parseExpression;
const parseScope = @import("../statements/block_statement.zig").parseScopedStatement;
const pt = @import("../type/parse_type_expression.zig");
const Precedence = @import("../precedence.zig").Precedence;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parsePropExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Expression {
    const kw = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .pipe)) return null;
    if (!try parser.expectPeek(allocator, .identifier)) return null;
    const label = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .pipe)) return null;
    parser.nextToken();
    const value = try allocator.create(ast.Expression);
    value.* = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;

    const s: Span = .mergeFromSpans(kw.span, parser.cur_tok.span);
    return .{
        .span = s,
        .expr = .{
            .prop_expr = .{
                .label = .{ .span = label.span, .value = label.lexeme },
                .value = value,
                .span = s,
            },
        },
    };
}
