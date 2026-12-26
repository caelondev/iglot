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
const Span = @import("../../lexer/tokens.zig").Span;

pub fn parseGenericParameters(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?[]ast.IdentifierExpression {
    var generics: std.ArrayList(ast.IdentifierExpression) = .empty;
    const open = parser.cur_tok;

    if (parser.peekTokenIs(.right_bracket)) {
        try parser.reportError(allocator, .{
            .span = Span.mergeFromSpans(open.span, parser.peek_tok.span),
            .severity = .err,
            .kind = .EmptyTypeParameters,
        });
        return null;
    }

    while (true) {
        if (!try parser.expectPeek(allocator, .identifier)) return null;
        try generics.append(allocator, .{
            .value = parser.cur_tok.lexeme,
            .span = parser.cur_tok.span,
        });

        if (!parser.peekTokenIs(.comma)) break;
        parser.nextToken();
        if (parser.peekTokenIs(.right_bracket)) break; // trailing comma
    }

    if (!try parser.expectPeek(allocator, .right_bracket)) return null;

    return try generics.toOwnedSlice(allocator);
}

pub fn parseOptionalGenericParameters(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?[]ast.IdentifierExpression {
    if (!parser.peekTokenIs(.left_bracket)) {
        var empty: std.ArrayList(ast.IdentifierExpression) = .empty;
        return try empty.toOwnedSlice(allocator);
    }

    parser.nextToken();
    return parseGenericParameters(parser, allocator);
}
