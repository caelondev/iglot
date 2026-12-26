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
const parseBlockStatement = @import("block_statement.zig").parseBlockStatement;
const parseOptionalGenericParameters = @import("../generics/parse_generic_parameters.zig").parseOptionalGenericParameters;
const pt = @import("../type/parse_type_expression.zig");
const Precedence = @import("../precedence.zig").Precedence;
const tokens = @import("../../lexer/tokens.zig");
const Span = tokens.Span;

pub const ParsedParameters = struct {
    items: []ast.FunctionParameter,
    has_self: bool,
};

pub const ReturnAndBody = struct {
    return_type: ast.TypeExpression,
    body: ast.BlockStatement,
};

pub fn parseFunctionDeclarationStatement(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ast.Statement {
    const keyword = parser.cur_tok;
    if (!try parser.expectPeek(allocator, .identifier)) {
        parser.skipMalformedBody();
        return null;
    }
    const fn_name: tokens.Token = parser.cur_tok;

    const fn_generics = try parseOptionalGenericParameters(parser, allocator) orelse {
        parser.skipMalformedBody();
        return null;
    };

    if (!try parser.expectPeek(allocator, .left_parenthesis)) {
        parser.skipMalformedBody();
        return null;
    }

    const fn_params = try parseFunctionParameters(parser, allocator, null) orelse {
        parser.skipMalformedBody();
        return null;
    };
    const fn_end_params_span = parser.cur_tok.span;

    const tail = try parseReturnTypeAndBody(parser, allocator) orelse return null;

    return .{
        .span = Span.mergeFromSpans(keyword.span, tail.body.span),
        .kind = .{
            .function_decl = .{
                .identifier = .{ .value = fn_name.lexeme, .span = fn_name.span },
                .generics = fn_generics,
                .return_type = tail.return_type,
                .parameters = fn_params.items,
                .body = tail.body,
                .span = Span.mergeFromSpans(keyword.span, fn_end_params_span),
            },
        },
    };
}

pub fn parseReturnTypeAndBody(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?ReturnAndBody {
    if (parser.peekTokenIs(.left_brace)) {
        try parser.reportError(allocator, .{
            .span = parser.cur_tok.span,
            .severity = .err,
            .kind = .MissingType,
        });
        parser.skipMalformedBody();
        return null;
    }

    parser.nextToken();
    const return_type = try pt.parseReturnTypeExpression(parser, allocator) orelse {
        parser.skipMalformedBody();
        return null;
    };

    if (!try parser.expectPeek(allocator, .colon)) return null;
    const body = try parseBlockStatement(parser, allocator) orelse return null;

    return .{ .return_type = return_type, .body = body };
}

pub fn parseFunctionParameters(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
    self_type: ?ast.TypeExpression,
) !?ParsedParameters {
    var params: std.ArrayList(ast.FunctionParameter) = .empty;
    var has_self = false;

    if (self_type) |target| {
        if (parser.peekTokenIs(.identifier) and std.mem.eql(u8, parser.peek_tok.lexeme, "self")) {
            parser.nextToken();
            has_self = true;
            try params.append(allocator, .{
                .span = parser.cur_tok.span,
                .identifier = .{ .value = parser.cur_tok.lexeme, .span = parser.cur_tok.span },
                .param_type = target,
            });

            if (parser.peekTokenIs(.box_colon)) {
                // `self :: T`, self never takes a type
                try parser.reportError(allocator, .{
                    .span = Span.mergeFromSpans(parser.cur_tok.span, parser.peek_tok.span),
                    .severity = .err,
                    .kind = .SelfTakesNoType,
                });
                return null;
            }

            if (parser.peekTokenIs(.comma)) {
                parser.nextToken();
            } else {
                if (!try parser.expectPeek(allocator, .right_parenthesis)) return null;
                return .{ .items = try params.toOwnedSlice(allocator), .has_self = true };
            }
        }
    }

    // `()` or `(self,)`
    if (parser.peek_tok.kind == .right_parenthesis) {
        parser.nextToken();
        return .{ .items = try params.toOwnedSlice(allocator), .has_self = has_self };
    }

    while (true) {
        parser.nextToken();

        const ident = parser.cur_tok;
        if (!try parser.expectPeek(allocator, .box_colon)) return null;
        parser.nextToken();
        const ident_type = try pt.parseTypeExpression(parser, allocator) orelse return null;

        try params.append(allocator, .{
            .span = Span.mergeFromSpans(ident.span, ident_type.span),
            .identifier = .{ .value = ident.lexeme, .span = ident.span },
            .param_type = ident_type,
        });

        if (parser.peek_tok.kind != .comma) break;
        parser.nextToken();
        if (parser.peek_tok.kind == .right_parenthesis) break; // trailing comma
    }

    if (!try parser.expectPeek(allocator, .right_parenthesis)) return null;

    return .{ .items = try params.toOwnedSlice(allocator), .has_self = has_self };
}
