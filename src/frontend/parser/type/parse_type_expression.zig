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

const IglotLexer = @import("../../lexer/lexer.zig").IglotLexer;
const tokens = @import("../../lexer/tokens.zig");
const ast = @import("../ast.zig");
const IglotDiagnostic = @import("../../../diagnostics/diagnostics.zig").IglotDiagnostic;

const nud_lit = @import("../nud/literals.zig");
const parseExpression = @import("../statements/parseExpression.zig").parseExpression;
const parseStatement = @import("../statements/parseStatement.zig").parseStatement;
const parseIdentifier = @import("../nud/literals.zig").parseIdentifier;
const Precedence = @import("../precedence.zig").Precedence;
const IglotParser = @import("../parser.zig").IglotParser;

/// assumes cur_tok is already sitting on the type token when called
pub fn parseTypeExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.TypeExpression {
    const tok = parser.cur_tok;

    switch (tok.kind) {
        .final => {
            parser.nextToken();
            const inner = try parseTypeExpression(parser, allocator) orelse return null;

            if (inner.kind == .final) {
                try parser.reportError(allocator, .{
                    .span = inner.span,
                    .severity = .err,
                    .kind = .RedundantFinal,
                });
                return null;
            }

            if (inner.kind == .constant) {
                try parser.reportError(allocator, .{
                    .span = inner.span,
                    .severity = .err,
                    .kind = .RedundantConst,
                });
                return null;
            }

            const inner_ptr = try allocator.create(ast.TypeExpression);
            inner_ptr.* = inner;

            return .{
                .span = tok.span,
                .mutability = .final,
                .kind = .{ .final = inner_ptr },
            };
        },

        .@"const" => {
            parser.nextToken();
            const inner = try parseTypeExpression(parser, allocator) orelse return null;

            if (inner.kind == .final) {
                try parser.reportError(allocator, .{
                    .span = inner.span,
                    .severity = .err,
                    .kind = .RedundantFinal,
                });
                return null;
            }

            if (inner.kind == .constant) {
                try parser.reportError(allocator, .{
                    .span = inner.span,
                    .severity = .err,
                    .kind = .RedundantConst,
                });
                return null;
            }

            const inner_ptr = try allocator.create(ast.TypeExpression);
            inner_ptr.* = inner;

            return .{
                .span = tok.span,
                .mutability = .constant,
                .kind = .{ .constant = inner_ptr },
            };
        },

        else => return parseType(parser, allocator, tok),
    }
}

pub fn parseReturnTypeExpression(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.TypeExpression {
    return parseType(parser, allocator, parser.cur_tok);
}

pub fn parseType(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    tok: tokens.Token,
) anyerror!?ast.TypeExpression {
    switch (tok.kind) {
        .identifier => {
            var result: ast.TypeExpression = .{
                .span = tok.span,
                .mutability = .mutable,
                .kind = .{ .identifier = tok.lexeme },
            };

            while (parser.peekTokenIs(.dot)) {
                parser.nextToken(); // cur = '.'
                if (!try parser.expectPeek(allocator, .identifier)) return null;
                const member_tok = parser.cur_tok;

                const obj_ptr = try allocator.create(ast.TypeExpression);
                obj_ptr.* = result;

                result = .{
                    .span = .mergeFromSpans(tok.span, member_tok.span),
                    .mutability = .mutable,
                    .kind = .{ .member = .{
                        .object = obj_ptr,
                        .property = .{ .span = member_tok.span, .value = member_tok.lexeme },
                    } },
                };
            }

            return result;
        },

        .left_bracket => {
            parser.nextToken();

            const size: ast.TypeExpression.ArraySize = blk: {
                switch (parser.cur_tok.kind) {
                    .identifier => {
                        if (std.mem.eql(u8, parser.cur_tok.lexeme, "_"))
                            break :blk .infer;
                    },
                    .dyn => break :blk .dynamic,
                    else => {},
                }

                const size_expr = try parseExpression(parser, allocator, Precedence.lowest.toInt()) orelse return null;
                const size_expr_ptr = try allocator.create(ast.Expression);
                size_expr_ptr.* = size_expr;
                break :blk .{ .expr = size_expr_ptr };
            };

            if (!try parser.expectPeek(allocator, .right_bracket)) return null;
            parser.nextToken();

            const elem = try parseTypeExpression(parser, allocator) orelse return null;
            const elem_ptr = try allocator.create(ast.TypeExpression);
            elem_ptr.* = elem;

            return .{
                .span = .mergeFromSpans(tok.span, elem.span),
                .mutability = .mutable,
                .kind = .{ .array = .{
                    .size = size,
                    .element_type = elem_ptr,
                } },
            };
        },

        .@"fn" => {
            if (!try parser.expectPeek(allocator, .left_parenthesis)) return null;

            var params: std.ArrayList(*ast.TypeExpression) = .empty;

            if (!parser.peekTokenIs(.right_parenthesis)) {
                parser.nextToken();

                const first = try parseTypeExpression(parser, allocator) orelse return null;
                const first_ptr = try allocator.create(ast.TypeExpression);
                first_ptr.* = first;
                try params.append(allocator, first_ptr);

                while (parser.peekTokenIs(.comma)) {
                    parser.nextToken();
                    parser.nextToken();

                    const param = try parseTypeExpression(parser, allocator) orelse return null;
                    const param_ptr = try allocator.create(ast.TypeExpression);
                    param_ptr.* = param;
                    try params.append(allocator, param_ptr);
                }
            }

            if (!try parser.expectPeek(allocator, .right_parenthesis)) return null;

            parser.nextToken();

            const ret = try parseReturnTypeExpression(parser, allocator) orelse return null;
            const ret_ptr = try allocator.create(ast.TypeExpression);
            ret_ptr.* = ret;

            return .{
                .span = .mergeFromSpans(tok.span, ret.span),
                .mutability = .mutable,
                .kind = .{
                    .function = .{
                        .parameters = try params.toOwnedSlice(allocator),
                        .return_type = ret_ptr,
                    },
                },
            };
        },

        .question => {
            parser.nextToken();
            const nullable_type = try parseType(parser, allocator, parser.cur_tok) orelse return null;
            const nullable_type_ptr = try allocator.create(ast.TypeExpression);
            nullable_type_ptr.* = nullable_type;

            return .{
                .span = .mergeFromSpans(tok.span, nullable_type.span),
                .mutability = .mutable,
                .kind = .{
                    .nullable = nullable_type_ptr,
                },
            };
        },

        else => |k| {
            try parser.reportError(allocator, .{
                .span = tok.span,
                .kind = .{ .UnexpectedTokenInType = .{ .found = k } },
            });
            return null;
        },
    }
}
