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
const IglotParser = @import("../parser.zig").IglotParser;
const parseExpression = @import("../statements/parseExpression.zig").parseExpression;
const ast = @import("../ast.zig");
const Span = @import("../../lexer/tokens.zig").Span;
const Precedence = @import("../precedence.zig").Precedence;

pub fn parseMemberExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    left: ast.Expression,
) !?ast.Expression {
    const left_ptr = try allocator.create(ast.Expression);
    left_ptr.* = left;
    errdefer allocator.destroy(left_ptr);

    if (parser.peekTokenIs(.question)) {
        parser.nextToken();
        return .{
            .span = .mergeFromSpans(left.span, parser.cur_tok.span),
            .expr = .{
                .member = .{
                    .object = left_ptr,
                    .property = .null_unwrap,
                },
            },
        };
    }
    if (!try parser.expectPeek(allocator, .identifier)) return null;

    const prop_tok = parser.cur_tok;

    return .{
        .span = .mergeFromSpans(left.span, prop_tok.span),
        .expr = .{
            .member = .{
                .object = left_ptr,
                .property = .{
                    .ident = .{
                        .value = prop_tok.lexeme,
                        .span = prop_tok.span,
                    },
                },
            },
        },
    };
}
