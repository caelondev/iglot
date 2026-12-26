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
const parseTypeExpression = @import("../type/parse_type_expression.zig").parseTypeExpression;
const Span = @import("../../lexer/tokens.zig").Span;
const Precedence = @import("../precedence.zig").Precedence;

pub fn parseVariableDeclaration(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const var_name = parser.cur_tok;
    parser.nextToken();

    var decl_type: ?ast.TypeExpression = null;
    if (!parser.peekTokenIs(.assign)) {
        parser.nextToken();
        decl_type = try parseTypeExpression(parser, allocator) orelse return null;
    }

    if (!try parser.expectPeek(allocator, .assign)) return null;
    parser.nextToken();

    const value = try parseExpression(
        parser,
        allocator,
        Precedence.lowest.toInt(),
    ) orelse return null;

    if (!try parser.expectSemicolon(allocator)) return null;

    const val_ptr = try allocator.create(ast.Expression);
    val_ptr.* = value;

    const span = Span.mergeFromSpans(var_name.span, value.span);

    return .{
        .span = span,
        .kind = .{
            .variable_declaration = .{
                .identifier = .{ .value = var_name.lexeme, .span = var_name.span },
                .type = decl_type,
                .value = val_ptr,
                .span = span,
            },
        },
    };
}
