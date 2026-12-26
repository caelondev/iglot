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
const pt = @import("../type/parse_type_expression.zig");
const Precedence = @import("../precedence.zig").Precedence;
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseReturnExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Expression {
    const keyword = parser.cur_tok;

    if (parser.peekTokenIs(.semicolon)) {
        return .{
            .span = keyword.span,
            .expr = .{
                .return_expr = .{
                    .return_value = null,
                    .span = keyword.span,
                },
            },
        };
    }

    parser.nextToken();

    const value = try allocator.create(ast.Expression);
    value.* = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;

    return .{
        .span = keyword.span,
        .expr = .{
            .return_expr = .{
                .return_value = value,
                .span = Span.mergeFromSpans(keyword.span, value.span),
            },
        },
    };
}
