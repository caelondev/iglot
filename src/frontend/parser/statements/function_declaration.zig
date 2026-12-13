const std = @import("std");
const ast = @import("../ast.zig");
const IglotParser = @import("../parser.zig").IglotParser;
const parseExpression = @import("parseExpression.zig").parseExpression;
const parseBlockStatement = @import("block_statement.zig").parseBlockStatement;
const pt = @import("../type/parse_type_expression.zig");
const Precedence = @import("../precedence.zig").Precedence;
const tokens = @import("../../lexer/tokens.zig");
const Span = tokens.Span;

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

    const fn_generics = try parseFunctionGenerics(parser, allocator) orelse {
        parser.skipMalformedBody();
        return null;
    };

    if (!try parser.expectPeek(allocator, .left_parenthesis)) {
        parser.skipMalformedBody();
        return null;
    }

    const fn_params = try parseFunctionParameters(parser, allocator) orelse {
        parser.skipMalformedBody();
        return null;
    };
    const fn_end_params_span = parser.cur_tok.span; // cur = ')'

    if (parser.peekIs(.left_brace)) {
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

    return .{
        .span = Span.mergeFromSpans(keyword.span, body.span),
        .kind = .{
            .function_decl = .{
                .identifier = .{ .value = fn_name.lexeme, .span = fn_name.span },
                .generics = fn_generics,
                .return_type = return_type,
                .parameters = fn_params,
                .body = body,
                .span = Span.mergeFromSpans(keyword.span, fn_end_params_span),
            },
        },
    };
}

fn parseFunctionGenerics(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?[]ast.IdentifierExpression {
    var generics: std.ArrayList(ast.IdentifierExpression) = .empty;

    if (!parser.peekIs(.left_bracket)) {
        return try generics.toOwnedSlice(allocator);
    }

    parser.nextToken(); // cur = '['
    const open = parser.cur_tok;

    if (parser.peekIs(.right_bracket)) {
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

        if (!parser.peekIs(.comma)) break;
        parser.nextToken(); // cur = comma
        if (parser.peekIs(.right_bracket)) break; // trailing comma
    }

    if (!try parser.expectPeek(allocator, .right_bracket)) return null;

    return try generics.toOwnedSlice(allocator);
}

fn parseFunctionParameters(
    parser: *IglotParser,
    allocator: std.mem.Allocator,
) !?[]ast.FunctionParameter {
    var params: std.ArrayList(ast.FunctionParameter) = .empty;

    if (parser.peek_tok.kind == .right_parenthesis) {
        parser.nextToken();
        return try params.toOwnedSlice(allocator);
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
        parser.nextToken(); // cur = comma
        if (parser.peek_tok.kind == .right_parenthesis) break; // trailing comma
    }

    if (!try parser.expectPeek(allocator, .right_parenthesis)) return null;

    return try params.toOwnedSlice(allocator);
}
