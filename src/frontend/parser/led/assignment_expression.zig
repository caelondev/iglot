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

pub fn parseAssignmentExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    left: ast.Expression,
) !?ast.Expression {
    parser.nextToken();
    const rhs = try parseExpression(parser, allocator, Precedence.assignment.toInt() - 1) orelse return null;
    const left_ptr = try allocator.create(ast.Expression);
    const rhs_ptr = try allocator.create(ast.Expression);
    left_ptr.* = left;
    rhs_ptr.* = rhs;

    return .{
        .span = Span.mergeFromSpans(left.span, rhs.span),
        .expr = .{
            .assignment = .{
                .assignee = left_ptr,
                .value = rhs_ptr,
            },
        },
    };
}
